import type { Step } from '@/core/presence';
import type { BridgeOfflineReason, BridgeStatus, WindowContext } from '@/contracts/messages';

const AREA_NAMES: Readonly<Record<string, string>> = {
  pull: 'pull request',
  pulls: 'pull requests',
  files: 'changed files',
  issue: 'issue',
  issues: 'issues',
  commits: 'commits',
  actions: 'checks',
  document: 'document',
  d: 'document',
  edit: 'document',
  c: 'chat',
  chat: 'chat',
  project: 'project',
  projects: 'projects',
  team: 'team',
};

function areaFor(path: string): string | null {
  const literal = path
    .split('/')
    .filter((seg) => seg && !seg.startsWith(':') && seg !== '…');
  const last = literal.at(-1);
  if (!last) return null;
  return AREA_NAMES[last] ?? last.replace(/[-_]+/g, ' ');
}

/** "GitHub pull request". Accepts either (site, path) or a learned place key. */
export function placeLabel(siteOrKey: string, path?: string | null): string {
  const [site, keyPath] =
    path === undefined && siteOrKey.includes(' /')
      ? [siteOrKey.slice(0, siteOrKey.indexOf(' /')), siteOrKey.slice(siteOrKey.indexOf(' /') + 1)]
      : [siteOrKey, path ?? null];
  const area = keyPath ? areaFor(keyPath) : null;
  return area ? `${site} ${area}` : site;
}

export function stepLabel(step: Step): string {
  const place = placeLabel(step.site, step.path);
  switch (step.kind) {
    case 'click':
      return `Clicked a ${step.target ?? 'control'}`;
    case 'visit':
      return `Opened ${place}`;
    case 'switch-tab':
      return `Switched to ${place}`;
    case 'switch-window':
      return `Changed window to ${place}`;
  }
}

function plural(n: number, word: string): string {
  return `${n} ${word}${n === 1 ? '' : 's'}`;
}

export function contextSummary(context: WindowContext): string {
  const parts = [plural(context.windows, 'window'), plural(context.tabs, 'tab')];
  if (context.watchedTabs > 0) parts.push(`${context.watchedTabs} watched`);
  return parts.join(', ');
}

const OFFLINE_COPY: Readonly<Record<BridgeOfflineReason, string>> = {
  mac_not_running: 'Butler for Mac isn’t running. Showing your last synced settings.',
  not_installed: 'Open Butler for Mac once to connect it to this browser.',
  not_allowed: 'Butler for Mac doesn’t recognise this copy of the extension. In Butler for Mac, choose Repair Chrome Connection.',
  update_required: 'Update Butler for Mac and this extension to keep them connected.',
  unknown: 'Can’t reach Butler for Mac. Showing your last synced settings.',
};

/** The sync line under the popup: what state the link to Butler for Mac is in, and what to do. */
export function syncNoteText(bridge: BridgeStatus, offline: BridgeOfflineReason | null): string {
  if (bridge === 'connected') return 'Settings synced with Butler for Mac';
  if (bridge === 'connecting') return 'Connecting to Butler for Mac';
  return OFFLINE_COPY[offline ?? 'unknown'];
}
