import { describe, expect, it } from 'vitest';
import wxtConfig from '../../wxt.config';

// Least privilege, per .agents/rules/chrome.md. Adding a permission is a reviewed decision:
// change this list deliberately, never to make a build pass.
const EXPECTED_PERMISSIONS = ['activeTab', 'contextMenus', 'nativeMessaging', 'scripting', 'storage'];
const FORBIDDEN = ['tabs', 'cookies', 'webRequest', 'webRequestBlocking', 'clipboardRead', '<all_urls>'];

type ManifestLike = {
  permissions?: string[];
  host_permissions?: string[];
  optional_host_permissions?: string[];
  commands?: Record<string, { suggested_key?: { default?: string; mac?: string }; description?: string }>;
};

const manifest = (wxtConfig.manifest ?? {}) as ManifestLike;

describe('MV3 manifest', () => {
  it('requests exactly the baseline permissions it uses', () => {
    expect([...(manifest.permissions ?? [])].sort()).toEqual(EXPECTED_PERMISSIONS);
  });

  it('never requests forbidden or broad access', () => {
    for (const forbidden of FORBIDDEN) {
      expect(manifest.permissions ?? []).not.toContain(forbidden);
      expect(manifest.optional_host_permissions ?? []).not.toContain(forbidden);
    }
    expect(manifest.host_permissions).toBeUndefined();
  });

  it('opens Butler from the keyboard', () => {
    const open = manifest.commands?._execute_action;
    expect(open?.suggested_key?.default).toBe('Alt+Shift+B');
    expect(open?.suggested_key?.mac).toBe('MacCtrl+Shift+B');
  });
});
