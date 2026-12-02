import { z } from 'zod';
import { SettingsPatchSchema, SettingsSchema } from '@/core/settings';
import { StepSchema } from '@/core/presence';
import { RunViewSchema } from '@/core/runs';

export const BridgeStatusSchema = z.enum(['connected', 'connecting', 'offline']);
export type BridgeStatus = z.infer<typeof BridgeStatusSchema>;

/** Where the user is right now, across every window. Counts only, no titles. */
export const WindowContextSchema = z.object({
  windows: z.number().int().min(0),
  tabs: z.number().int().min(0),
  /** Tabs on sites the user has granted. */
  watchedTabs: z.number().int().min(0),
  activeSite: z.string().nullable(),
  activeWatched: z.boolean(),
});
export type WindowContext = Readonly<z.infer<typeof WindowContextSchema>>;

export const PatternSchema = z.object({ from: z.string(), to: z.string(), count: z.number().int().min(1) });

/**
 * Everything the popup renders. Sent by the background over a long-lived port and
 * validated on arrival: the popup never trusts a message by casting it.
 */
export const PresenceViewSchema = z.object({
  settings: SettingsSchema,
  mode: z.enum(['listening', 'building']),
  bridge: BridgeStatusSchema,
  context: WindowContextSchema,
  latest: StepSchema.nullable(),
  runs: z.array(RunViewSchema),
  recording: z.array(StepSchema),
  suggestedName: z.string().nullable(),
  patterns: z.array(PatternSchema),
  drafts: z.object({ total: z.number().int().min(0), unsynced: z.number().int().min(0) }),
});
export type PresenceView = z.infer<typeof PresenceViewSchema>;

export const PopupRequestSchema = z.discriminatedUnion('type', [
  z.object({ type: z.literal('set-mode'), mode: z.enum(['listening', 'building']) }),
  z.object({ type: z.literal('patch-settings'), patch: SettingsPatchSchema }),
  z.object({ type: z.literal('save-recording'), name: z.string().trim().min(1).max(60) }),
  z.object({ type: z.literal('discard-recording') }),
  z.object({ type: z.literal('sites-changed') }),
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
  mode: 'listening' | 'building';
  stepCount: number;
}>;

export const PRESENCE_PORT = 'butler-presence';
