import { z } from 'zod';
import { SettingsPatchSchema, type Settings } from '@/core/settings';
import type { Mode, Pattern, Step } from '@/core/presence';
import type { CandidateOffer } from '@/background/candidate';

export type BridgeStatus = 'connected' | 'connecting' | 'offline';

/** Why the bridge is offline, so the popup can say what to do about it. */
export type BridgeOfflineReason =
  | 'not_installed'
  | 'not_allowed'
  | 'mac_not_running'
  | 'update_required'
  | 'unknown';

/** Where the user is right now, across every window. Counts only, no titles. */
export type WindowContext = Readonly<{
  windows: number;
  tabs: number;
  /** Tabs on sites the user has granted. */
  watchedTabs: number;
  activeSite: string | null;
  activeWatched: boolean;
}>;

/** Everything the popup renders. Sent by the background over a long-lived port. */
export type PresenceView = Readonly<{
  settings: Settings;
  mode: Mode;
  bridge: BridgeStatus;
  /** Set only while `bridge` is 'offline'. */
  bridgeOffline: BridgeOfflineReason | null;
  context: WindowContext;
  trail: readonly Step[];
  recording: readonly Step[];
  patterns: readonly Pattern[];
  savedDrafts: number;
  /** Active suggestion from Butler for Mac, if any (task-uiux 10.2). */
  candidate: CandidateOffer | null;
}>;

export const PopupRequestSchema = z.discriminatedUnion('type', [
  z.object({ type: z.literal('set-mode'), mode: z.enum(['listening', 'building']) }),
  z.object({ type: z.literal('patch-settings'), patch: SettingsPatchSchema }),
  z.object({ type: z.literal('save-recording'), name: z.string().trim().min(1).max(60) }),
  z.object({ type: z.literal('discard-recording') }),
  z.object({ type: z.literal('sites-changed') }),
  z.object({ type: z.literal('candidate-decision'), choice: z.enum(['open', 'dismiss']) }),
]);

export type PopupRequest = z.infer<typeof PopupRequestSchema>;

/** Sent from the on-page cursor to the background. */
export const ContentMessageSchema = z.discriminatedUnion('type', [
  z.object({ type: z.literal('content-hello') }),
  z.object({ type: z.literal('content-click'), target: z.string().min(1).max(24) }),
]);

export type ContentMessage = z.infer<typeof ContentMessageSchema>;

/** Sent from the background to the on-page cursor. */
export type CursorConfig = Readonly<{
  type: 'cursor-config';
  visible: boolean;
  mode: Mode;
  stepCount: number;
}>;

export const PRESENCE_PORT = 'butler-presence';
