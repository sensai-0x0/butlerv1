import { browser } from 'wxt/browser';
import { log } from '@/lib/log';
import { toPlace } from '@/core/anonymize';
import type { Step } from '@/core/presence';
import type { WindowContext } from '@/contracts/messages';

type StepKind = Step['kind'];

type Handlers = Readonly<{
  onStep: (step: Step, origin: string | null) => void;
  onContext: (context: WindowContext) => void;
  onTabActivated?: (tabId: number, url?: string) => void;
  onTabUpdated?: (tabId: number, change: { url?: string; status?: string }) => void;
  onTabRemoved?: (tabId: number) => void;
}>;

const UNKNOWN_SITE = 'Another site';
const CONTEXT_DEBOUNCE_MS = 150;

export const EMPTY_CONTEXT: WindowContext = {
  windows: 0,
  tabs: 0,
  watchedTabs: 0,
  activeSite: null,
  activeWatched: false,
};

/**
 * Tracks tab and window focus across every window. Without the `tabs` permission Chrome
 * only reveals URLs for sites the user granted, which is exactly the privacy boundary
 * we want: everything else collapses to "Another site".
 */
export class WindowTracker {
  private contextTimer: ReturnType<typeof setTimeout> | null = null;

  constructor(private readonly handlers: Handlers) {}

  start(): void {
    browser.tabs.onActivated.addListener(({ tabId }) => {
      void this.emitForTab(tabId, 'switch-tab');
    });
    browser.windows.onFocusChanged.addListener((windowId) => {
      if (windowId === browser.windows.WINDOW_ID_NONE) return;
      void this.emitForActiveTab(windowId, 'switch-window');
    });
    browser.tabs.onUpdated.addListener((tabId, change, tab) => {
      if (change.url !== undefined || change.status === 'loading') {
        this.handlers.onTabUpdated?.(tabId, {
          ...(change.url === undefined ? {} : { url: change.url }),
          ...(change.status === undefined ? {} : { status: change.status }),
        });
      }
      if (change.status === 'complete' && tab.active) void this.emitForTab(tabId, 'visit');
      if (change.status === 'complete' || change.url) this.refreshContext();
    });
    browser.tabs.onCreated.addListener(() => this.refreshContext());
    browser.tabs.onRemoved.addListener((tabId) => {
      this.handlers.onTabRemoved?.(tabId);
      this.refreshContext();
    });
    browser.windows.onCreated.addListener(() => this.refreshContext());
    browser.windows.onRemoved.addListener(() => this.refreshContext());
    this.refreshContext();
  }

  /** Recomputes counts, debounced so a burst of tab events does one query. */
  refreshContext(): void {
    if (this.contextTimer) clearTimeout(this.contextTimer);
    this.contextTimer = setTimeout(() => {
      this.contextTimer = null;
      void this.computeContext().then(this.handlers.onContext);
    }, CONTEXT_DEBOUNCE_MS);
  }

  private async computeContext(): Promise<WindowContext> {
    try {
      const windows = await browser.windows.getAll({ populate: true, windowTypes: ['normal'] });
      const tabs = windows.flatMap((w) => w.tabs ?? []);
      const focused = windows.find((w) => w.focused) ?? windows[0];
      const active = focused?.tabs?.find((t) => t.active);
      const activePlace = toPlace(active?.url);
      return {
        windows: windows.length,
        tabs: tabs.length,
        watchedTabs: tabs.filter((t) => toPlace(t.url)?.origin).length,
        activeSite: activePlace?.site ?? (active ? UNKNOWN_SITE : null),
        activeWatched: Boolean(activePlace?.origin),
      };
    } catch (error) {
      log.warn('window context unavailable', error);
      return EMPTY_CONTEXT;
    }
  }

  private async emitForActiveTab(windowId: number, kind: StepKind): Promise<void> {
    try {
      const [tab] = await browser.tabs.query({ active: true, windowId });
      if (tab?.id !== undefined) await this.emitForTab(tab.id, kind);
    } catch (error) {
      log.warn('active tab lookup failed', error);
    }
  }

  private async emitForTab(tabId: number, kind: StepKind): Promise<void> {
    try {
      const tab = await browser.tabs.get(tabId);
      if (kind === 'switch-tab') {
        this.handlers.onTabActivated?.(tabId, tab.url);
      }
      if (tab.incognito) return;
      const place = toPlace(tab.url);
      const step: Step = {
        id: crypto.randomUUID(),
        at: Date.now(),
        kind,
        site: place?.site ?? UNKNOWN_SITE,
        path: place?.path ?? null,
      };
      this.handlers.onStep(step, place?.origin ?? null);
      this.refreshContext();
    } catch (error) {
      // Tabs can close between the event and the lookup; that is not an error worth surfacing.
      log.warn('tab lookup failed', error);
    }
  }
}
