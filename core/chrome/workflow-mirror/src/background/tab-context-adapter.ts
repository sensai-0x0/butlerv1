import { browser } from 'wxt/browser';
import { BrowserSnapshotSchema, type BrowserSnapshot } from '@/contracts/snapshots';
import { normalizePath } from '@/core/anonymize';
import { log } from '@/lib/log';

export type TabCaptureSource =
  | 'toolbar_action'
  | 'context_menu'
  | 'keyboard_shortcut'
  | 'popup'
  | 'sidepanel';

export type TabCaptureRequest = Readonly<{
  tabId?: number;
  source: TabCaptureSource;
  generation: number;
  selectionText?: string;
}>;

export type TabCaptureFailureReason =
  | 'no_active_tab'
  | 'incognito_excluded'
  | 'unsupported_url'
  | 'sensitive_path'
  | 'script_failed';

export type ExplicitTabContext = Readonly<{
  snapshot: BrowserSnapshot;
  url: string;
  title: string;
  selectionText: string;
  visibleText: string;
  excludedPasswordCount: number;
}>;

export type TabCaptureResult =
  | Readonly<{ ok: true; context: ExplicitTabContext }>
  | Readonly<{ ok: false; reason: TabCaptureFailureReason }>;

export type ExtractedPagePayload = Readonly<{
  title: string;
  selectionText: string;
  visibleText: string;
  domVersion: number;
  excludedPasswordCount: number;
}>;

export type TabContextAdapterDeps = Readonly<{
  allowIncognito?: boolean;
  now?: () => number;
}>;

const MAX_VISIBLE_TEXT_CHARS = 16_384;
const MAX_SELECTION_CHARS = 8_192;
const SENSITIVE_PATH_PATTERNS = [
  /(?:^|\/)\.env(?:\.|$)/i,
  /(?:^|\/)\.git(?:\/|$)/i,
  /(?:^|\/)\.aws(?:\/|$)/i,
  /(?:^|\/)\.ssh(?:\/|$)/i,
  /(?:^|\/)(?:secrets?|credentials?)(?:\/|$|\.)/i,
] as const;

export function isSensitivePath(pathname: string): boolean {
  return SENSITIVE_PATH_PATTERNS.some((pattern) => pattern.test(pathname));
}

function isExtensionUrl(url: string | undefined): boolean {
  return typeof url === 'string' && url.startsWith('chrome-extension://');
}

function isSupportedWebUrl(url: string | undefined): URL | null {
  if (!url) return null;
  try {
    const parsed = new URL(url);
    if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') return null;
    return parsed;
  } catch {
    return null;
  }
}

/**
 * Isolated-world DOM reader executed strictly on explicit user trigger.
 * Never touches password/hidden inputs or mutates host DOM.
 */
export function extractPageContextScript(): ExtractedPagePayload {
  const MAX_TEXT = 16_384;
  const MAX_SEL = 8_192;

  const isSensitiveElement = (el: Element | null): boolean => {
    let curr: Element | null = el;
    while (curr) {
      const tag = curr.tagName;
      if (tag === 'SCRIPT' || tag === 'STYLE' || tag === 'NOSCRIPT' || tag === 'TEMPLATE') {
        return true;
      }
      if (curr.hasAttribute('hidden')) return true;
      if (tag === 'INPUT') {
        const inputType = (curr as HTMLInputElement).type.toLowerCase();
        if (inputType === 'password' || inputType === 'hidden') return true;
      }
      curr = curr.parentElement;
    }
    return false;
  };

  const activeEl = document.activeElement;
  const activeIsSensitive =
    activeEl instanceof HTMLInputElement &&
    (activeEl.type.toLowerCase() === 'password' || activeEl.type.toLowerCase() === 'hidden');

  const rawSelection = activeIsSensitive ? '' : (window.getSelection()?.toString() ?? '');
  const selectionText = rawSelection.trim().slice(0, MAX_SEL);

  const chunks: string[] = [];
  let charCount = 0;
  if (document.body) {
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
    let node = walker.nextNode();
    while (node && charCount < MAX_TEXT) {
      const parent = node.parentElement;
      if (!isSensitiveElement(parent)) {
        const text = (node.textContent ?? '').replace(/\s+/g, ' ').trim();
        if (text.length > 0) {
          const remaining = MAX_TEXT - charCount;
          const slice = text.slice(0, remaining);
          chunks.push(slice);
          charCount += slice.length + 1;
        }
      }
      node = walker.nextNode();
    }
  }

  const excludedPasswordCount = document.querySelectorAll(
    'input[type="password"], input[type="hidden"]',
  ).length;
  const rawVersion = Number(document.documentElement?.getAttribute('data-butler-dom-version'));
  const domVersion = Number.isInteger(rawVersion) && rawVersion >= 0 ? rawVersion : 1;

  return {
    title: (document.title ?? '').trim(),
    selectionText,
    visibleText: chunks.join('\n').slice(0, MAX_TEXT),
    domVersion,
    excludedPasswordCount,
  };
}

export class TabContextAdapter {
  private readonly allowIncognito: boolean;
  private readonly now: () => number;
  private lastActiveWebTabId: number | undefined;

  constructor(deps: TabContextAdapterDeps = {}) {
    this.allowIncognito = deps.allowIncognito ?? false;
    this.now = deps.now ?? (() => Date.now());
  }

  /** Passive lifecycle hint only: records last web tab ID without inspecting DOM. */
  noteActiveTab(tabId: number, url?: string): void {
    if (isExtensionUrl(url)) return;
    this.lastActiveWebTabId = tabId;
  }

  noteTabUpdated(tabId: number): void {
    void tabId;
    // Intentionally passive: never triggers scripting or capture.
  }

  noteTabRemoved(tabId: number): void {
    if (this.lastActiveWebTabId === tabId) {
      this.lastActiveWebTabId = undefined;
    }
  }

  getLastActiveWebTabId(): number | undefined {
    return this.lastActiveWebTabId;
  }

  async resolveActiveWebTabId(): Promise<number | undefined> {
    if (this.lastActiveWebTabId !== undefined) {
      return this.lastActiveWebTabId;
    }
    try {
      const tabs = await browser.tabs.query({ active: true, lastFocusedWindow: true });
      const webTab = tabs.find((t) => t.id !== undefined && !isExtensionUrl(t.url));
      if (webTab?.id !== undefined) {
        this.lastActiveWebTabId = webTab.id;
        return webTab.id;
      }
    } catch {
      log.warn('active tab lookup failed');
    }
    return undefined;
  }

  async captureExplicitContext(request: TabCaptureRequest): Promise<TabCaptureResult> {
    const tabId = request.tabId ?? (await this.resolveActiveWebTabId());
    if (tabId === undefined) {
      return { ok: false, reason: 'no_active_tab' };
    }

    let tab: chrome.tabs.Tab;
    try {
      tab = await browser.tabs.get(tabId);
    } catch {
      log.warn('tab lookup failed for explicit capture');
      return { ok: false, reason: 'no_active_tab' };
    }

    if (tab.incognito && !this.allowIncognito) {
      return { ok: false, reason: 'incognito_excluded' };
    }

    if (tab.url === undefined && request.source === 'context_menu' && request.selectionText !== undefined) {
      const selectionText = request.selectionText.slice(0, MAX_SELECTION_CHARS);
      const snapshot = BrowserSnapshotSchema.parse({
        tabId,
        windowId: tab.windowId ?? 0,
        origin: 'active-selection',
        normalizedPath: '/',
        domVersion: 1,
        generation: request.generation,
        capturedAtMs: this.now(),
      });
      this.lastActiveWebTabId = tabId;
      return {
        ok: true,
        context: {
          snapshot,
          url: 'active-selection:///',
          title: (tab.title ?? '').trim(),
          selectionText,
          visibleText: selectionText.slice(0, MAX_VISIBLE_TEXT_CHARS),
          excludedPasswordCount: 0,
        },
      };
    }

    const parsedUrl = isSupportedWebUrl(tab.url);
    if (!parsedUrl) {
      return { ok: false, reason: 'unsupported_url' };
    }

    if (isSensitivePath(parsedUrl.pathname)) {
      return { ok: false, reason: 'sensitive_path' };
    }

    let extracted: ExtractedPagePayload | null = null;
    try {
      const results = await browser.scripting.executeScript({
        target: { tabId },
        world: 'ISOLATED',
        func: extractPageContextScript,
      });
      const firstResult = results[0]?.result as ExtractedPagePayload | undefined;
      if (firstResult && typeof firstResult.visibleText === 'string') {
        extracted = firstResult;
      }
    } catch {
      if (request.selectionText === undefined) {
        log.warn('explicit capture script failed');
        return { ok: false, reason: 'script_failed' };
      }
    }

    if (!extracted && request.selectionText === undefined) {
      return { ok: false, reason: 'script_failed' };
    }

    const selectionText = (
      extracted?.selectionText ||
      request.selectionText ||
      ''
    ).slice(0, MAX_SELECTION_CHARS);
    const visibleText = (
      extracted?.visibleText ||
      request.selectionText ||
      ''
    ).slice(0, MAX_VISIBLE_TEXT_CHARS);
    const title = (extracted?.title || tab.title || '').trim();
    const domVersion = extracted?.domVersion ?? 1;
    const excludedPasswordCount = extracted?.excludedPasswordCount ?? 0;

    const snapshot = BrowserSnapshotSchema.parse({
      tabId,
      windowId: tab.windowId ?? 0,
      origin: parsedUrl.origin,
      normalizedPath: normalizePath(parsedUrl.pathname),
      domVersion,
      generation: request.generation,
      capturedAtMs: this.now(),
    });

    this.lastActiveWebTabId = tabId;

    return {
      ok: true,
      context: {
        snapshot,
        url: parsedUrl.toString(),
        title,
        selectionText,
        visibleText,
        excludedPasswordCount,
      },
    };
  }
}
