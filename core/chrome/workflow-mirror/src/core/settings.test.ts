import { describe, expect, it } from 'vitest';
import { DEFAULT_SETTINGS, applyMacConsent, parseSettings, patchSettings } from './settings';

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
