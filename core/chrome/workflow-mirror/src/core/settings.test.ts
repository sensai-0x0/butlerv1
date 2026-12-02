import { describe, expect, it } from 'vitest';
import { DEFAULT_SETTINGS, applyMacConsent, applyMacConsentPayload, parseSettings, patchSettings } from './settings';

describe('parseSettings', () => {
  it('fails closed to defaults on malformed data', () => {
    expect(parseSettings({ enabled: 'yes' })).toEqual(DEFAULT_SETTINGS);
    expect(parseSettings(null)).toEqual(DEFAULT_SETTINGS);
  });

  it('keeps learning off by default', () => {
    expect(DEFAULT_SETTINGS.learningEnabled).toBe(false);
  });

  it('drops unknown and duplicate site ids', () => {
    expect(parseSettings({ siteIds: ['github', 'evil', 'github'] }).siteIds).toEqual(['github']);
  });
});

describe('applyMacConsent', () => {
  it('lets the Mac app override shared keys and stamps the sync time', () => {
    const { settings } = applyMacConsent(DEFAULT_SETTINGS, { enabled: false, learningEnabled: true }, 42);
    expect(settings.enabled).toBe(false);
    expect(settings.learningEnabled).toBe(true);
    expect(settings.macSyncedAtMs).toBe(42);
  });

  it('leaves Chrome-only keys alone', () => {
    const current = { ...DEFAULT_SETTINGS, showCursor: false, siteIds: ['linear'] };
    const { settings } = applyMacConsent(current, { enabled: true }, 1);
    expect(settings.showCursor).toBe(false);
    expect(settings.siteIds).toEqual(['linear']);
  });

  it('revokes learning when the Mac turns it off or bumps the consent generation', () => {
    const on = { ...DEFAULT_SETTINGS, learningEnabled: true, consentGeneration: 3 };
    expect(applyMacConsent(on, { learningEnabled: false }, 1).learningRevoked).toBe(true);
    expect(applyMacConsent(on, { consentGeneration: 4 }, 1).learningRevoked).toBe(true);
    expect(applyMacConsent(on, { learningEnabled: true, consentGeneration: 3 }, 1).learningRevoked).toBe(
      false,
    );
  });

  it('does not mutate the input', () => {
    const frozen = Object.freeze({ ...DEFAULT_SETTINGS });
    expect(() => applyMacConsent(frozen, { enabled: false }, 1)).not.toThrow();
    expect(frozen.enabled).toBe(true);
  });
});

describe('patchSettings', () => {
  it('reports only changed Mac-owned keys for sync', () => {
    const result = patchSettings(DEFAULT_SETTINGS, { learningEnabled: true, showCursor: false });
    expect(result.macPatch).toEqual({ learningEnabled: true });
    expect(result.settings.showCursor).toBe(false);
  });

  it('returns no Mac patch for Chrome-only changes', () => {
    expect(patchSettings(DEFAULT_SETTINGS, { siteIds: ['github'] }).macPatch).toBeNull();
  });

  it('flags learning revocation when switched off locally', () => {
    const on = { ...DEFAULT_SETTINGS, learningEnabled: true };
    expect(patchSettings(on, { learningEnabled: false }).learningRevoked).toBe(true);
  });
});

describe('applyMacConsentPayload (unsolicited pushes from the Mac)', () => {
  const learning = { ...DEFAULT_SETTINGS, enabled: true, learningEnabled: true, consentGeneration: 4 };

  it('forgets learning when the Mac pushes a newer consentGeneration', () => {
    const result = applyMacConsentPayload(learning, { learningEnabled: false, consentGeneration: 5 }, 10);
    expect(result).not.toBeNull();
    expect(result?.learningRevoked).toBe(true);
    expect(result?.settings.learningEnabled).toBe(false);
    expect(result?.settings.consentGeneration).toBe(5);
  });

  it('forgets learning on a newer consentGeneration even if learning stays on', () => {
    const result = applyMacConsentPayload(learning, { learningEnabled: true, consentGeneration: 6 }, 10);
    expect(result?.learningRevoked).toBe(true);
  });

  it('stops recording when the Mac pauses Butler', () => {
    const result = applyMacConsentPayload(learning, { enabled: false, consentGeneration: 4 }, 10);
    expect(result?.stopRecording).toBe(true);
    expect(result?.learningRevoked).toBe(false);
  });

  it('ignores a stale push with an older consentGeneration', () => {
    expect(applyMacConsentPayload(learning, { learningEnabled: true, consentGeneration: 3 }, 10)).toBeNull();
  });

  it('ignores a malformed payload', () => {
    expect(applyMacConsentPayload(learning, { enabled: 'no' }, 10)).toBeNull();
    expect(applyMacConsentPayload(learning, null, 10)).toBeNull();
    expect(applyMacConsentPayload(learning, { supportedVersions: [1] }, 10)).toBeNull();
  });
});
