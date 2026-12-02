import { browser } from 'wxt/browser';
import { log } from '@/lib/log';
import { toPlace } from '@/core/anonymize';
import { topPatterns, type Step } from '@/core/presence';
import { applyMacConsentPayload, patchSettings, parseSettings } from '@/core/settings';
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
import {
  ChromeRuntimeMessageSchema,
  type PopupStateResponse,
} from '@/contracts/runtime-messages';
import { BridgeClient } from './bridge';
import { broadcastCursor, grantedOrigins, syncCursorRegistration } from './cursor';
import { BADGE_SUGGESTION_TITLE, SessionController } from './session-controller';
import { Store, type StoreSnapshot } from './store';
import { TabContextAdapter } from './tab-context-adapter';
import { EMPTY_CONTEXT, WindowTracker } from './windows';

export const CONTEXT_MENU_ID = 'butler-turn-selection-into-workflow';
export { BADGE_SUGGESTION_TITLE };

const BUILDING_BADGE_COLOR = '#B5412F';
const SUGGESTION_BADGE_COLOR = '#2F5D50';

function isExtensionUrl(url: string | undefined): boolean {
  return typeof url === 'string' && url.startsWith('chrome-extension://');
}

/** Wires store, bridge, window tracker, explicit capture, and UI surfaces together. */
export class Controller {
  private readonly store = new Store();
  private context: WindowContext = EMPTY_CONTEXT;
  private readonly views = new Set<(view: PresenceView) => void>();
  private readonly tabAdapter = new TabContextAdapter();
  private readonly session = new SessionController({
    tabAdapter: this.tabAdapter,
    onStateChange: () => {
      void this.updateBadge(this.store.current);
      this.publish();
    },
  });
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
    onTabActivated: (tabId, url) => {
      if (isExtensionUrl(url)) return;
      this.tabAdapter.noteActiveTab(tabId, url);
      this.session.setActiveTab(tabId);
    },
    onTabUpdated: (tabId, change) => {
      this.tabAdapter.noteTabUpdated(tabId);
      if (change.url !== undefined || change.status === 'loading') {
        this.session.invalidateTab(tabId, 'navigation');
      }
    },
    onTabRemoved: (tabId) => {
      this.tabAdapter.noteTabRemoved(tabId);
      this.session.removeTab(tabId);
    },
  });

  async start(): Promise<void> {
    await this.store.load();
    this.store.subscribe((snapshot) => this.onStoreChange(snapshot));
    this.windows.start();
    this.bridge.connect();
    await this.registerContextMenus();
    await syncCursorRegistration(this.store.current.settings.enabled);
    await this.updateBadge(this.store.current);
  }

  async registerContextMenus(): Promise<void> {
    try {
      if (!browser.contextMenus) return;
      await browser.contextMenus.removeAll();
      browser.contextMenus.create({
        id: CONTEXT_MENU_ID,
        title: 'Turn selection into workflow',
        contexts: ['selection'],
      });
    } catch (error) {
      log.warn('context menu registration failed', error);
    }
  }

  async handleContextMenuClick(
    info: chrome.contextMenus.OnClickData,
    tab?: chrome.tabs.Tab,
  ): Promise<void> {
    if (info.menuItemId !== CONTEXT_MENU_ID || tab?.id === undefined) return;
    if (!this.store.current.settings.enabled) return;
    await this.session.startWorkflow({
      tabId: tab.id,
      source: 'context_menu',
      ...(info.selectionText === undefined ? {} : { selectionText: info.selectionText }),
    });
    await this.updateBadge(this.store.current);
  }

  async handleRuntimeMessage(
    raw: unknown,
    sender: chrome.runtime.MessageSender,
  ): Promise<unknown> {
    const parsed = ChromeRuntimeMessageSchema.safeParse(raw);
    if (!parsed.success) {
      return { ok: false, error: 'Unsupported runtime message' };
    }

    const msg = parsed.data;
    const senderTabId = isExtensionUrl(sender.tab?.url) ? undefined : sender.tab?.id;

    switch (msg.type) {
      case 'get_popup_state': {
        if (!this.store.current.settings.enabled) {
          const disabled: PopupStateResponse = {
            status: 'disabled',
            generation: 0,
            candidate: null,
            message: 'Butler is paused.',
          };
          return disabled;
        }
        if (msg.tabId !== undefined) {
          this.tabAdapter.noteActiveTab(msg.tabId);
          this.session.setActiveTab(msg.tabId);
        }
        return this.session.getPopupState(msg.tabId ?? senderTabId);
      }
      case 'start_workflow': {
        if (!this.store.current.settings.enabled) {
          return { ok: false, error: 'Butler is paused.' };
        }
        const targetTabId = msg.tabId ?? senderTabId;
        const res = await this.session.startWorkflow({
          ...(targetTabId === undefined ? {} : { tabId: targetTabId }),
          source: msg.source,
          ...(msg.selectionText === undefined ? {} : { selectionText: msg.selectionText }),
        });
        await this.updateBadge(this.store.current);
        return res;
      }
      case 'popup_decision': {
        const res = await this.session.handlePopupDecision(
          {
            decision: msg.decision,
            generation: msg.generation,
            ...(msg.candidateId === undefined ? {} : { candidateId: msg.candidateId }),
          },
          senderTabId,
        );
        await this.updateBadge(this.store.current);
        return res;
      }
      default:
        return { ok: false, error: `Unhandled message type: ${msg.type}` };
    }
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
    if (envelope.type === 'candidate_offer' || envelope.type === 'candidate_clear') {
      this.session.handleBridgeEnvelope(envelope);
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
    this.store.setSettings(result.settings);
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
      bridgeOffline: this.bridge.offlineReason,
      context: this.context,
      trail: presence.trail,
      recording: presence.recording,
      patterns: settings.learningEnabled ? topPatterns(presence) : [],
      savedDrafts: drafts.length,
    };
  }

  private publish(): void {
    const view = this.view();
    this.views.forEach((push) => push(view));
  }

  private async updateBadge({ settings, presence }: StoreSnapshot): Promise<void> {
    try {
      const building = settings.enabled && presence.mode === 'building';
      const hasSuggestion = settings.enabled && !building && this.session.hasActiveCandidate();
      const text = !settings.enabled
        ? ''
        : building
          ? String(presence.recording.length)
          : hasSuggestion
            ? '1'
            : '';

      await browser.action.setBadgeText({ text });
      if (building) {
        await browser.action.setBadgeBackgroundColor({ color: BUILDING_BADGE_COLOR });
      } else if (hasSuggestion) {
        await browser.action.setBadgeBackgroundColor({ color: SUGGESTION_BADGE_COLOR });
      }

      await browser.action.setTitle({
        title: !settings.enabled
          ? 'Butler is paused'
          : building
            ? `Butler is recording a workflow, ${presence.recording.length} steps`
            : hasSuggestion
              ? BADGE_SUGGESTION_TITLE
              : 'Butler is listening',
      });
    } catch (error) {
      log.warn('badge update failed', error);
    }
  }
}
