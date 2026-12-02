import { normalizePath, toPlace } from '@/core/anonymize';
import { ContextEventPayloadSchema, type ContextEventPayload } from '@/contracts/bridge';

/** The one context-menu item. Selection text leaves the page only when the user picks it. */
export const SELECTION_MENU_ID = 'butler-turn-selection-into-workflow';
export const SELECTION_MENU_TITLE = 'Turn selection into workflow';
export const MAX_SELECTION_CHARS = 8_192;

const SENSITIVE_PATH_PATTERNS: readonly RegExp[] = [
  /(?:^|\/)\.env(?:\.|$)/i,
  /(?:^|\/)\.git(?:\/|$)/i,
  /(?:^|\/)\.aws(?:\/|$)/i,
  /(?:^|\/)\.ssh(?:\/|$)/i,
  /(?:^|\/)(?:secrets?|credentials?)(?:\/|$|\.)/i,
];

export function isSensitivePath(pathname: string): boolean {
  return SENSITIVE_PATH_PATTERNS.some((pattern) => pattern.test(pathname));
}

function webPage(url: string | undefined): URL | null {
  if (!url) return null;
  try {
    const parsed = new URL(url);
    return parsed.protocol === 'http:' || parsed.protocol === 'https:' ? parsed : null;
  } catch {
    return null;
  }
}

/**
 * The `context_event` for an explicit "Turn selection into workflow" on one tab, or null when
 * there is nothing to send. It carries the origin and a normalised path, never the URL, query or
 * fragment, and refuses non-web pages and sensitive paths. The Mac answers with an offer or a clear.
 */
export function selectionContextEvent(
  tabUrl: string | undefined,
  selectionText: string | undefined,
): ContextEventPayload | null {
  const page = webPage(tabUrl);
  const text = (selectionText ?? '').trim().slice(0, MAX_SELECTION_CHARS);
  if (!page || !text || isSensitivePath(page.pathname)) return null;

  const parsed = ContextEventPayloadSchema.safeParse({
    rootKey: 'chrome',
    contextKey: 'selection',
    origin: page.origin,
    // Preset sites get their own rules (e.g. GitHub owner/repo collapse); others the generic ones.
    normalizedPath: toPlace(page.href)?.path ?? normalizePath(page.pathname),
    domVersion: 1,
    isFocused: true,
    selectionText: text,
  });
  return parsed.success ? parsed.data : null;
}
