import type { PresenceView } from '@/contracts/messages';
import { TOKENS } from '@/ui/tokens.generated';

/**
 * The enso's states, shared with Butler for Mac (docs/uiux-recommendations.md, principle 1).
 * Chrome adds `offline`: the Mac isn't reachable, so the ring is drawn broken (dashed).
 */
export type EnsoState = 'listening' | 'offering' | 'recording' | 'paused' | 'offline';

export type EnsoPresence = Readonly<{ state: EnsoState; status: string }>;

/** Paused wins, then a missing Mac, then recording, then an offer, then listening. */
export function ensoPresence(view: PresenceView): EnsoPresence {
  if (!view.settings.enabled) return { state: 'paused', status: 'Paused. Nothing is observed.' };
  if (view.bridge === 'offline') return { state: 'offline', status: 'Not connected to your Mac' };
  if (view.mode === 'building') {
    const n = view.recording.length;
    return { state: 'recording', status: n === 0 ? 'Recording' : `Recording, ${n} step${n === 1 ? '' : 's'}` };
  }
  if (view.candidate) return { state: 'offering', status: '1 suggestion' };
  if (view.context.activeWatched && view.context.activeSite) {
    return { state: 'listening', status: `Listening on ${view.context.activeSite}` };
  }
  if (view.bridge === 'connecting') return { state: 'listening', status: 'Connecting to your Mac' };
  return { state: 'listening', status: 'Connected. Off on this site.' };
}

/** How much of the ring is drawn, out of 100 (the same values the Mac uses). */
export const ENSO_ARC: Readonly<Record<EnsoState, number>> = {
  listening: 74,
  offering: 100,
  recording: 100,
  paused: 58,
  offline: 40,
};

/** Room grows with the work: 340 at rest, 600 while recording so the steps sit beside the controls. */
export function popupWidth(view: PresenceView): number {
  const recording = view.settings.enabled && view.mode === 'building';
  return recording ? TOKENS.size.chromeRecordingWidth : TOKENS.size.chromePopupWidth;
}
