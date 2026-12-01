import { browser } from 'wxt/browser';
import { log } from '@/lib/log';
import { toPlace } from '@/core/anonymize';
import { topPatterns, type Step } from '@/core/presence';
import { MacConsentSchema, applyMacConsent, patchSettings, parseSettings } from '@/core/settings';
import { SITE_PRESETS } from '@/core/sites';
import type { BridgeEnvelope } from '@/contracts/bridge';
import {
  ContentMessageSchema,
  PopupRequestSchema,
  type CursorConfig,
  type PopupRequest,
  type PresenceView,
  type WindowContext,
} from '@/contracts/messages';
import { BridgeClient } from './bridge';
import { decisionPayload, isActive, parseOffer, type CandidateOffer } from './candidate';
import { broadcastCursor, grantedOrigins, syncCursorRegistration } from './cursor';
import { Store, type StoreSnapshot } from './store';
import { EMPTY_CONTEXT, WindowTracker } from './windows';

const BUILDING_BADGE_COLOR = '#B5412F';
const OFFER_BADGE_COLOR = '#4A6656';

/** Wires store, bridge, window tracker and UI surfaces together. Owns no state itself. */
export class Controller {
  private readonly store = new Store();
  private context: WindowContext = EMPTY_CONTEXT;
  private candidate: CandidateOffer | null = null;
  private candidateTimer: ReturnType<typeof setTimeout> | null = null;
  private readonly views = new Set<(view: PresenceView) => void>();
  private readonly bridge = new BridgeClient({
    onEnvelope: (envelope) => this.handleEnvelope(envelope),
    onStatus: () => this.publish(),
  });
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
    await syncCursorRegistration(this.store.current.settings.enabled);
    await this.updateBadge(this.store.current);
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
      case 'save-recording':
        if (presence.recording.length === 0) return;
        this.store.saveDraft(request.name, presence.recording, Date.now());
        this.store.dispatch({ type: 'discard-recording' });
        return;
      case 'sites-changed':
        await this.handlePermissionsChanged();
        return;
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
    if (envelope.type !== 'hello_ack' && envelope.type !== 'consent_update') return;
    const consent = MacConsentSchema.safeParse(envelope.payload);
    if (!consent.success) {
      log.warn('bridge consent payload rejected');
      return;
    }
    const result = applyMacConsent(this.store.current.settings, consent.data, Date.now());
    if (result.learningRevoked) this.store.dispatch({ type: 'forget-learning' });
    if (!result.settings.enabled) {
      this.store.dispatch({ type: 'discard-recording' });
      this.setCandidate(null);
    }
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

  private view(): PresenceView {
    const { settings, presence, drafts } = this.store.current;
    return {
      settings,
      mode: presence.mode,
      bridge: this.bridge.status,
      context: this.context,
      trail: presence.trail,
      recording: presence.recording,
      patterns: settings.learningEnabled ? topPatterns(presence) : [],
      savedDrafts: drafts.length,
      candidate: isActive(this.candidate, Date.now()) ? this.candidate : null,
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
