import { describe, expect, it } from 'vitest';
import type { PresenceView } from '@/contracts/messages';
import { DEFAULT_SETTINGS } from '@/core/settings';
import { ensoPresence, popupWidth } from './presence';

function view(overrides: Partial<PresenceView> = {}): PresenceView {
  return {
    settings: { ...DEFAULT_SETTINGS, onboarded: true, siteIds: ['github'] },
    mode: 'listening',
    bridge: 'connected',
    bridgeOffline: null,
    context: { windows: 1, tabs: 3, watchedTabs: 1, activeSite: 'GitHub', activeWatched: true },
    latest: null,
    runs: [],
    recording: [],
    suggestedName: null,
    patterns: [],
    drafts: { total: 0, unsynced: 0 },
    candidate: null,
    activeReflection: { status: 'idle' },
    workflowSaved: null,
    ...overrides,
  };
}

describe('the enso in the popup', () => {
  it('listens when connected with nothing to offer', () => {
    expect(ensoPresence(view())).toEqual({ state: 'listening', status: 'Listening on GitHub' });
  });

  it('says so when the current site is not watched', () => {
    const context = { windows: 1, tabs: 1, watchedTabs: 0, activeSite: 'Another site', activeWatched: false };
    expect(ensoPresence(view({ context })).status).toBe('Connected. Off on this site.');
  });

  it('offers when the Mac sent a suggestion', () => {
    const candidate = { candidateId: 'c1', targetSummary: 'Open the PR', reason: 'Usual next', expiresAtMs: 1 };
    expect(ensoPresence(view({ candidate } as Partial<PresenceView>)).state).toBe('offering');
  });

  it('records while building, counting steps', () => {
    const step = { id: 's1', at: 1, kind: 'visit', site: 'GitHub', path: null } as const;
    expect(ensoPresence(view({ mode: 'building', recording: [step] } as Partial<PresenceView>))).toEqual({
      state: 'recording',
      status: 'Recording, 1 step',
    });
  });

  it('pauses above everything else', () => {
    const settings = { ...DEFAULT_SETTINGS, onboarded: true, enabled: false };
    expect(ensoPresence(view({ settings, mode: 'building' })).state).toBe('paused');
  });

  it('shows a disconnected Mac as a wide gap', () => {
    expect(ensoPresence(view({ bridge: 'offline', bridgeOffline: 'mac_not_running' }))).toEqual({
      state: 'offline',
      status: 'Not connected to your Mac',
    });
  });
});

describe('room grows with the work', () => {
  it('is 340 wide, and 600 while building', () => {
    expect(popupWidth(view())).toBe(340);
    expect(popupWidth(view({ mode: 'building' }))).toBe(600);
  });

  it('stays narrow while paused, even mid-recording', () => {
    const settings = { ...DEFAULT_SETTINGS, onboarded: true, enabled: false };
    expect(popupWidth(view({ settings, mode: 'building' }))).toBe(340);
  });
});
