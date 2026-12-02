import fs from 'node:fs';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import { EXTENSION_PUBLIC_KEY } from '@/contracts/identity';
import { ALL_PRESET_ORIGINS } from '@/core/sites';
import wxtConfig from '../../wxt.config';

const ROOT_DIR = path.resolve(__dirname, '../..');
const BUILT_MANIFEST_PATH = path.join(ROOT_DIR, '.output/chrome-mv3/manifest.json');

const EXPECTED_PERMISSIONS = [
  'activeTab',
  'contextMenus',
  'nativeMessaging',
  'scripting',
  'sidePanel',
  'storage',
] as const;

const FORBIDDEN_PERMISSIONS = [
  'tabs',
  'cookies',
  'webRequest',
  'webRequestBlocking',
  'clipboardRead',
  '<all_urls>',
] as const;

type ManifestLike = {
  manifest_version?: number;
  minimum_chrome_version?: string;
  permissions?: string[];
  host_permissions?: string[];
  optional_host_permissions?: string[];
  action?: { default_title?: string; default_popup?: string };
  commands?: Record<string, { suggested_key?: { default?: string; mac?: string }; description?: string }>;
  key?: string;
};

describe('MV3 least-privilege manifest (Phase 1.1)', () => {
  it('declares exact 6 baseline permissions, narrow optional hosts, key, and _execute_action in wxt.config.ts', () => {
    const manifest = (wxtConfig.manifest ?? {}) as ManifestLike;

    expect([...(manifest.permissions ?? [])].sort()).toEqual([...EXPECTED_PERMISSIONS]);
    for (const forbidden of FORBIDDEN_PERMISSIONS) {
      expect(manifest.permissions ?? []).not.toContain(forbidden);
      expect(manifest.optional_host_permissions ?? []).not.toContain(forbidden);
    }
    expect(manifest.host_permissions).toBeUndefined();

    expect(manifest.optional_host_permissions).toContain('https://*.notion.so/*');
    expect(manifest.optional_host_permissions).toContain('https://www.notion.so/*');
    expect(manifest.optional_host_permissions).toContain('https://linear.app/*');
    for (const origin of ALL_PRESET_ORIGINS) {
      expect(manifest.optional_host_permissions).toContain(origin);
    }

    expect(manifest.key).toBe(EXTENSION_PUBLIC_KEY);
    expect(manifest.action?.default_title).toBe('Start workflow');
    expect(manifest.commands?._execute_action?.suggested_key?.default).toBeTruthy();
    expect(manifest.commands?._execute_action?.suggested_key?.mac).toBeTruthy();
  });

  it('produces matching least-privilege .output/chrome-mv3/manifest.json', () => {
    expect(fs.existsSync(BUILT_MANIFEST_PATH)).toBe(true);
    const built = JSON.parse(fs.readFileSync(BUILT_MANIFEST_PATH, 'utf8')) as ManifestLike;

    expect(built.manifest_version).toBe(3);
    expect([...(built.permissions ?? [])].sort()).toEqual([...EXPECTED_PERMISSIONS]);
    for (const forbidden of FORBIDDEN_PERMISSIONS) {
      expect(built.permissions ?? []).not.toContain(forbidden);
      expect(built.optional_host_permissions ?? []).not.toContain(forbidden);
    }
    expect(built.host_permissions).toBeUndefined();
    expect(built.optional_host_permissions).toContain('https://*.notion.so/*');
    expect(built.optional_host_permissions).toContain('https://www.notion.so/*');
    expect(built.optional_host_permissions).toContain('https://linear.app/*');
    expect(built.key).toBe(EXTENSION_PUBLIC_KEY);
    expect(built.action?.default_title).toBe('Start workflow');
    expect(built.commands?._execute_action?.suggested_key?.default).toBeTruthy();
  });
});
