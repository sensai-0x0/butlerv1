import { browser } from 'wxt/browser';
import { log } from '@/lib/log';
import { toPlace } from '@/core/anonymize';
import { topPatterns, type Step } from '@/core/presence';
import { describeRuns, suggestName } from '@/core/runs';
import { applyMacConsentPayload, patchSettings, parseSettings } from '@/core/settings';
import { SITE_PRESETS } from '@/core/sites';
import { BUNDLED_MODEL } from '@/core/workflowModel';
import type { BridgeEnvelope } from '@/contracts/bridge';
import {
  ContentMessageSchema,
  PopupRequestSchema,
  type CursorConfig,
  type PopupRequest,
  type ActiveReflectionView,
  type PresenceView,
  type WindowContext,
} from '@/contracts/messages';
import { TOKENS } from '@/ui/tokens.generated';
import { BridgeClient } from './bridge';
import { decisionPayload, isActive, parseOffer, type CandidateOffer } from './candidate';
import { broadcastCursor, grantedOrigins, syncCursorRegistration } from './cursor';
import { Store, type StoreSnapshot } from './store';
import { SELECTION_MENU_ID, SELECTION_MENU_TITLE, selectionContextEvent } from './selection';
import { MacSync, type ActivityInput } from './sync';
import { EMPTY_CONTEXT, WindowTracker } from './windows';

const BUILDING_BADGE_COLOR = TOKENS.color.record.light;
const OFFER_BADGE_COLOR = TOKENS.color.accent.light;

/** Wires store, bridge, window tracker and UI surfaces together. Owns no state itself. */
export class Controller {
  private readonly store = new Store();
  private context: WindowContext = EMPTY_CONTEXT;
  private candidate: CandidateOffer | null = null;
  private candidateTimer: ReturnType<typeof setTimeout> | null = null;
  private readonly views = new Set<(view: PresenceView) => void>();
  private activeReflection: ActiveReflectionView = { status: 'idle' };
  private workflowSaved: PresenceView['workflowSaved'] = null;
  private readonly bridge = new BridgeClient({
    onEnvelope: (envelope) => this.handleEnvelope(envelope),
    onStatus: (status) => {
      if (status === 'connected') this.sync.onConnected();
      // A request in flight can't be answered once the Mac is gone; don't leave "Opening…" up.
      if (status === 'offline' && this.activeReflection.status === 'opening') {
        this.activeReflection = { status: 'idle' };
      }
      this.publish();
    },
  });
  private readonly sync = new MacSync(this.bridge, this.store, () => this.activity());
  private readonly windows = new WindowTracker({
    onStep: (step, origin) => this.handleStep(step, origin),
    onContext: (context) => {
      this.context = context;
      this.publish();
    },
  });

  async start(): Promise<void> {
    await this.store.load();
    this.store.subscribe((snapshot) => this.onStoreChange(snapshot));
    this.windows.start();
    this.bridge.connect();
    await this.registerSelectionMenu();
    await syncCursorRegistration(this.store.current.settings.enabled);
    await this.updateBadge(this.store.current);
  }

  /** Registers "Turn selection into workflow" for selected text only. Safe to call on every start. */
  async registerSelectionMenu(): Promise<void> {
    try {
      await browser.contextMenus.removeAll();
      browser.contextMenus.create({ id: SELECTION_MENU_ID, title: SELECTION_MENU_TITLE, contexts: ['selection'] });
    } catch (error) {
      log.warn('context menu registration failed', error);
    }
  }

  /**
   * The user explicitly asked Butler about their selection: send it once as a `context_event`.
   * The Mac replies with a candidate offer (shown by the existing card) or a clear.
   */
  handleSelectionMenu(menuItemId: string | number, selectionText: string | undefined, tabUrl: string | undefined): void {
    if (menuItemId !== SELECTION_MENU_ID || !this.store.current.settings.enabled) return;
    const payload = selectionContextEvent(tabUrl, selectionText);
    if (!payload) {
      log.warn('selection not sent: empty, unsupported page, or sensitive path');
      return;
    }
    this.bridge.send('context_event', payload);
  }

  /** Popup views subscribe here; returns an unsubscribe function. */
  attachView(push: (view: PresenceView) => void): () => void {
    this.views.add(push);
    push(this.view());
    return () => this.views.delete(push);
  }

  handlePopupRequest(raw: unknown): void {
    const parsed = PopupRequestSchema.safeParse(raw);
    if (!parsed.success) {
      log.warn('popup sent an invalid request');
      return;
    }
    void this.applyPopupRequest(parsed.data);
  }

  /** Handles one-off messages from the on-page cursor. Returns a reply or undefined. */
  handleContentMessage(raw: unknown, senderUrl: string | undefined): CursorConfig | undefined {
    const parsed = ContentMessageSchema.safeParse(raw);
    if (!parsed.success) return undefined;
    if (parsed.data.type === 'content-hello') return this.cursorConfig();

    const { settings, presence } = this.store.current;
    if (!settings.enabled || presence.mode !== 'building') return undefined;
    const place = toPlace(senderUrl);
    if (!place?.origin) return undefined;
    const step: Step = {
      id: crypto.randomUUID(),
      at: Date.now(),
      kind: 'click',
      site: place.site,
      path: place.path,
      target: parsed.data.target,
    };
    this.store.dispatch({ type: 'step', step, learning: settings.learningEnabled });
    return undefined;
  }

  async handlePermissionsChanged(): Promise<void> {
    const granted = new Set(await grantedOrigins());
    const siteIds = SITE_PRESETS.filter((s) => s.origins.every((o) => granted.has(o))).map((s) => s.id);
    this.store.setSettings(parseSettings({ ...this.store.current.settings, siteIds }));
    await syncCursorRegistration(this.store.current.settings.enabled);
    this.windows.refreshContext();
  }

  private async applyPopupRequest(request: PopupRequest): Promise<void> {
    const { settings, presence } = this.store.current;
    switch (request.type) {
      case 'set-mode':
        if (settings.enabled) this.store.dispatch({ type: 'set-mode', mode: request.mode });
        return;
      case 'discard-recording':
        this.store.dispatch({ type: 'discard-recording' });
        return;
      case 'save-recording': {
        if (presence.recording.length === 0) return;
        const recognized = describeRuns(presence.recording, BUNDLED_MODEL, Date.now())[0]?.workflow ?? null;
        const draft = this.store.saveDraft(request.name, presence.recording, recognized?.id ?? null, Date.now());
        this.store.dispatch({ type: 'discard-recording' });
        this.sync.sendDraft(draft);
        return;
      }
      case 'sites-changed':
        await this.handlePermissionsChanged();
        return;
      case 'open-active-reflection': {
        const sent = this.bridge.send('active_reflection_open', request.draftId === undefined ? {} : { draftId: request.draftId });
        this.activeReflection = sent ? { status: 'opening' } : { status: 'idle' };
        this.publish();
        return;
      }
      case 'candidate-decision':
        if (isActive(this.candidate, Date.now())) {
          this.bridge.send('preview_decision', decisionPayload(this.candidate, request.choice), request.choice === 'open');
        }
        this.setCandidate(null);
        return;
      case 'patch-settings': {
        const result = patchSettings(settings, request.patch);
        if (result.learningRevoked) this.store.dispatch({ type: 'forget-learning' });
        if (!result.settings.enabled) this.store.dispatch({ type: 'discard-recording' });
        this.store.setSettings(result.settings);
        if (result.macPatch) this.bridge.send('consent_update', result.macPatch);
        if (request.patch.enabled !== undefined) await syncCursorRegistration(result.settings.enabled);
        return;
      }
    }
  }

  private handleStep(step: Step, origin: string | null): void {
    const { settings } = this.store.current;
    if (!settings.enabled) return;
    this.store.dispatch({ type: 'step', step, learning: settings.learningEnabled });
    if (settings.learningEnabled && origin && step.path) {
      this.bridge.send('context_event', {
        rootKey: 'chrome',
        contextKey: 'tab',
        origin,
        normalizedPath: step.path,
        domVersion: 1,
        isFocused: true,
      });
    }
  }

  private handleEnvelope(envelope: BridgeEnvelope): void {
    if (envelope.type === 'candidate_offer') {
      const offer = parseOffer(envelope.payload, Date.now());
      if (!offer) log.warn('bridge candidate offer rejected');
      if (this.store.current.settings.enabled) this.setCandidate(offer);
      return;
    }
    if (envelope.type === 'candidate_clear') {
      this.setCandidate(null);
      return;
    }
    if (envelope.type === 'active_reflection_ack') {
      const { status, draftId } = envelope.payload;
      this.activeReflection = draftId === undefined ? { status } : { status, draftId };
      this.publish();
      return;
    }
    if (envelope.type === 'workflow_saved') {
      this.workflowSaved = envelope.payload;
      this.publish();
      return;
    }
    if (envelope.type === 'workflow_draft_ack') {
      this.sync.handleAck(envelope.payload);
      return;
    }
    if (envelope.type !== 'hello_ack' && envelope.type !== 'consent_update') return;
    const result = applyMacConsentPayload(this.store.current.settings, envelope.payload, Date.now());
    if (!result) {
      log.warn('bridge consent payload rejected or stale');
      return;
    }
    if (result.learningRevoked) this.store.dispatch({ type: 'forget-learning' });
    if (result.stopRecording) this.store.dispatch({ type: 'discard-recording' });
    if (!result.settings.enabled) this.setCandidate(null);
    this.store.setSettings(result.settings);
  }

  /** One candidate at a time; it clears itself at expiry so a stale badge never lingers. */
  private setCandidate(next: CandidateOffer | null): void {
    if (this.candidateTimer) clearTimeout(this.candidateTimer);
    this.candidateTimer = null;
    this.candidate = next;
    if (next) {
      this.candidateTimer = setTimeout(() => this.setCandidate(null), Math.max(0, next.expiresAtMs - Date.now()));
    }
    this.publish();
    void this.updateBadge(this.store.current);
  }

  private onStoreChange(snapshot: StoreSnapshot): void {
    this.publish();
    this.sync.scheduleActivity();
    void this.updateBadge(snapshot);
    void broadcastCursor(this.cursorConfig());
  }

  private cursorConfig(): CursorConfig {
    const { settings, presence } = this.store.current;
    return {
      type: 'cursor-config',
      visible: settings.enabled && settings.showCursor,
      mode: presence.mode,
      stepCount: presence.recording.length,
    };
  }

  private activity(): ActivityInput {
    const { settings, presence } = this.store.current;
    return {
      enabled: settings.enabled,
      mode: presence.mode,
      recordingSteps: presence.recording.length,
      runs: describeRuns(presence.trail, BUNDLED_MODEL, Date.now()),
    };
  }

  private view(): PresenceView {
    const { settings, presence, drafts } = this.store.current;
    return {
      settings,
      mode: presence.mode,
      bridge: this.bridge.status,
      bridgeOffline: this.bridge.offlineReason,
      context: this.context,
      latest: presence.trail.at(-1) ?? null,
      runs: [...describeRuns(presence.trail, BUNDLED_MODEL, Date.now())],
      recording: [...presence.recording],
      suggestedName: suggestName(presence.recording, BUNDLED_MODEL),
      patterns: settings.learningEnabled ? [...topPatterns(presence)] : [],
      drafts: { total: drafts.length, unsynced: this.store.unsyncedDrafts().length },
      candidate: isActive(this.candidate, Date.now()) ? this.candidate : null,
      activeReflection: this.activeReflection,
      workflowSaved: this.workflowSaved,
    };
  }

  private publish(): void {
    const view = this.view();
    this.views.forEach((push) => push(view));
  }

  private async updateBadge({ settings, presence }: StoreSnapshot): Promise<void> {
    try {
      const building = settings.enabled && presence.mode === 'building';
      const offering = settings.enabled && !building && isActive(this.candidate, Date.now());
      const text = building ? String(presence.recording.length) : offering ? '1' : '';
      await browser.action.setBadgeText({ text });
      if (text) await browser.action.setBadgeBackgroundColor({ color: building ? BUILDING_BADGE_COLOR : OFFER_BADGE_COLOR });
      await browser.action.setTitle({
        title: !settings.enabled
          ? 'Butler is paused'
          : building
            ? `Butler is recording a workflow, ${presence.recording.length} steps`
            : offering
              ? 'Butler: 1 suggestion for this page'
              : 'Butler is listening',
      });
    } catch (error) {
      log.warn('badge update failed', error);
    }
  }
}
