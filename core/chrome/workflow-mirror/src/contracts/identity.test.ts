import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import { NATIVE_HOST_NAME } from './bridge';
import { BUTLER_EXTENSION_ID, BUTLER_EXTENSION_ORIGIN, EXTENSION_PUBLIC_KEY } from './identity';

const IDENTITY_PATH = path.resolve(
  path.dirname(fileURLToPath(import.meta.url)),
  '../../../../../shared/bridge/identity.json',
);

type Identity = { nativeHostName: string; chromeExtension: { id: string; publicKey: string } };
const shared = JSON.parse(readFileSync(IDENTITY_PATH, 'utf8')) as Identity;

/** Chrome's rule: SHA-256 of the DER public key, first 32 hex digits, 0-f mapped to a-p. */
function extensionIdFromKey(base64Der: string): string {
  const hex = createHash('sha256').update(Buffer.from(base64Der, 'base64')).digest('hex').slice(0, 32);
  return [...hex].map((c) => String.fromCharCode('a'.charCodeAt(0) + parseInt(c, 16))).join('');
}

describe('extension identity', () => {
  it('derives BUTLER_EXTENSION_ID from the manifest public key', () => {
    expect(extensionIdFromKey(EXTENSION_PUBLIC_KEY)).toBe(BUTLER_EXTENSION_ID);
  });

  it('matches shared/bridge/identity.json, which the Mac app also checks', () => {
    expect(EXTENSION_PUBLIC_KEY).toBe(shared.chromeExtension.publicKey);
    expect(BUTLER_EXTENSION_ID).toBe(shared.chromeExtension.id);
    expect(NATIVE_HOST_NAME).toBe(shared.nativeHostName);
  });

  it('exposes the exact origin string Chrome checks in allowed_origins', () => {
    expect(BUTLER_EXTENSION_ORIGIN).toBe(`chrome-extension://${BUTLER_EXTENSION_ID}/`);
  });
});
