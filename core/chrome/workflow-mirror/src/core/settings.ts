import { z } from 'zod';
import {
  ConsentUpdatePayloadSchema,
  HelloAckPayloadSchema,
  type ConsentUpdatePayload,
} from '@/contracts/bridge';
import { SITE_PRESETS } from './sites';

const KNOWN_SITE_IDS = new Set(SITE_PRESETS.map((s) => s.id));

/**
 * One settings object. `enabled`, `learningEnabled` and `consentGeneration` are owned by
 * Butler for Mac and mirrored here; the rest only exist in Chrome.
 */
export const SettingsSchema = z.object({
  enabled: z.boolean().default(true),
  learningEnabled: z.boolean().default(false),
  consentGeneration: z.number().int().min(0).default(0),
  showCursor: z.boolean().default(true),
  siteIds: z
    .array(z.string())
    .default([])
    .transform((ids) => [...new Set(ids.filter((id) => KNOWN_SITE_IDS.has(id)))]),
  onboarded: z.boolean().default(false),
  macSyncedAtMs: z.number().int().min(0).nullable().default(null),
});

export type Settings = z.infer<typeof SettingsSchema>;

export const DEFAULT_SETTINGS: Settings = SettingsSchema.parse({});

/** Parses stored settings; malformed data fails closed to defaults. */
export function parseSettings(raw: unknown): Settings {
  const result = SettingsSchema.safeParse(raw ?? {});
  return result.success ? result.data : DEFAULT_SETTINGS;
}

const IncomingMacConsentSchema = HelloAckPayloadSchema.or(ConsentUpdatePayloadSchema);

export type MacConsent = ConsentUpdatePayload;

export type ConsentResult = Readonly<{
  settings: Settings;
  /** True when anything learned so far must be thrown away. */
  learningRevoked: boolean;
}>;

/** Applies a `hello_ack` / `consent_update` payload from the Mac app. The Mac wins. */
export function applyMacConsent(current: Settings, consent: MacConsent, nowMs: number): ConsentResult {
  const next: Settings = {
    ...current,
    enabled: consent.enabled ?? current.enabled,
    learningEnabled: consent.learningEnabled ?? current.learningEnabled,
    consentGeneration: consent.consentGeneration ?? current.consentGeneration,
    macSyncedAtMs: nowMs,
  };
  const turnedOff = current.learningEnabled && !next.learningEnabled;
  const newGeneration = next.consentGeneration !== current.consentGeneration;
  return { settings: next, learningRevoked: turnedOff || newGeneration };
}

export type MacConsentEffects = ConsentResult &
  Readonly<{
    /** Butler was paused: any in-progress recording must be thrown away. */
    stopRecording: boolean;
  }>;

/**
 * Validates and applies a consent payload from Butler for Mac (hello_ack or an unsolicited
 * consent_update push). Returns null for a malformed payload, a version-only ack, or a stale
 * one whose consentGeneration is older than what Chrome already has, so a late message can
 * never re-enable learning that was revoked.
 */
export function applyMacConsentPayload(current: Settings, payload: unknown, nowMs: number): MacConsentEffects | null {
  const parsed = IncomingMacConsentSchema.safeParse(payload);
  if (!parsed.success) return null;
  const { enabled, learningEnabled, consentGeneration } = parsed.data;
  if (enabled === undefined && learningEnabled === undefined && consentGeneration === undefined) {
    return null;
  }
  if (consentGeneration !== undefined && consentGeneration < current.consentGeneration) return null;
  const result = applyMacConsent(current, { enabled, learningEnabled, consentGeneration }, nowMs);
  return { ...result, stopRecording: !result.settings.enabled };
}

export const SettingsPatchSchema = z
  .object({
    enabled: z.boolean(),
    learningEnabled: z.boolean(),
    showCursor: z.boolean(),
    siteIds: z.array(z.string()),
    onboarded: z.boolean(),
  })
  .partial()
  .strict();

export type SettingsPatch = z.infer<typeof SettingsPatchSchema>;

export type PatchResult = Readonly<{
  settings: Settings;
  /** Keys that belong to the Mac app and must be sent as `consent_update`. */
  macPatch: MacConsent | null;
  learningRevoked: boolean;
}>;

/** Applies a change made in the extension UI and reports what must sync to the Mac. */
export function patchSettings(current: Settings, patch: SettingsPatch): PatchResult {
  const merged = parseSettings({ ...current, ...patch });
  const macPatch: MacConsent = {
    ...(patch.enabled !== undefined && patch.enabled !== current.enabled
      ? { enabled: patch.enabled }
      : {}),
    ...(patch.learningEnabled !== undefined && patch.learningEnabled !== current.learningEnabled
      ? { learningEnabled: patch.learningEnabled }
      : {}),
  };
  return {
    settings: merged,
    macPatch: Object.keys(macPatch).length > 0 ? macPatch : null,
    learningRevoked: current.learningEnabled && !merged.learningEnabled,
  };
}
