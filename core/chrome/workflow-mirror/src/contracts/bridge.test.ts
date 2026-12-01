import { readFileSync, readdirSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import { BRIDGE_MESSAGE_TYPES, BridgeEnvelopeSchema, NATIVE_HOST_NAME, makeEnvelope } from './bridge';

/** Shared cross-runtime vectors; the Swift suite (BridgeContractTests.swift) loads the same files. */
const REPO_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../../../..');
const FIXTURES = path.join(REPO_ROOT, 'shared/schemas/fixtures/bridge');
const SCHEMA_PATH = path.join(REPO_ROOT, 'shared/schemas/BridgeEnvelope.schema.json');

type JsonSchema = {
  required: string[];
  properties: Record<string, { enum?: string[] }>;
};

function readJson(file: string): unknown {
  return JSON.parse(readFileSync(file, 'utf8')) as unknown;
}

function fixtures(kind: 'valid' | 'invalid'): Array<[string, unknown]> {
  const dir = path.join(FIXTURES, kind);
  return readdirSync(dir)
    .filter((name) => name.endsWith('.json'))
    .sort()
    .map((name) => [name, readJson(path.join(dir, name))]);
}

const schema = readJson(SCHEMA_PATH) as JsonSchema;

describe('BridgeEnvelope contract (shared fixtures)', () => {
  it('has one valid fixture per message type', () => {
    const types = fixtures('valid').map(([, envelope]) => (envelope as { type: string }).type);
    expect([...types].sort()).toEqual([...BRIDGE_MESSAGE_TYPES].sort());
  });

  it.each(fixtures('valid'))('accepts valid/%s unchanged', (_name, envelope) => {
    const parsed = BridgeEnvelopeSchema.safeParse(envelope);
    expect(parsed.success).toBe(true);
    expect(parsed.data).toEqual(envelope);
  });

  it.each(fixtures('invalid'))('rejects invalid/%s', (_name, envelope) => {
    expect(BridgeEnvelopeSchema.safeParse(envelope).success).toBe(false);
  });
});

describe('Zod mirror matches BridgeEnvelope.schema.json', () => {
  it('uses the same message type enum', () => {
    expect([...BRIDGE_MESSAGE_TYPES].sort()).toEqual([...(schema.properties.type?.enum ?? [])].sort());
  });

  it('uses the same sourceClient enum', () => {
    expect(BridgeEnvelopeSchema.shape.sourceClient.options.slice().sort()).toEqual(
      [...(schema.properties.sourceClient?.enum ?? [])].sort(),
    );
  });

  it('declares the same properties and required keys', () => {
    expect(Object.keys(BridgeEnvelopeSchema.shape).sort()).toEqual(Object.keys(schema.properties).sort());
    const required = Object.entries(BridgeEnvelopeSchema.shape)
      .filter(([, field]) => !field.isOptional())
      .map(([key]) => key);
    expect(required.sort()).toEqual([...schema.required].sort());
  });
});

describe('makeEnvelope', () => {
  it('builds a schema-valid chrome envelope with a fresh msgId', () => {
    const a = makeEnvelope('hello', { client: 'chrome-extension' }, 3, 1_000);
    const b = makeEnvelope('hello', { client: 'chrome-extension' }, 3, 1_000);
    expect(BridgeEnvelopeSchema.parse(a)).toEqual(a);
    expect(a).toMatchObject({ protocolVersion: 1, sourceClient: 'chrome', generation: 3, sentAtMs: 1_000, type: 'hello' });
    expect(a.msgId).not.toBe(b.msgId);
  });

  it('omits butlerInitiated unless given, matching the Swift encoder', () => {
    expect('butlerInitiated' in makeEnvelope('context_event', {}, 0, 0)).toBe(false);
    expect(makeEnvelope('context_event', {}, 0, 0, true).butlerInitiated).toBe(true);
  });

  it('targets the host name registered by the Mac app', () => {
    expect(NATIVE_HOST_NAME).toBe('com.metacogna.butler.bridge');
  });
});
