import { readFileSync, readdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { Ajv2020 } from 'ajv/dist/2020';
import { describe, expect, it } from 'vitest';
import { BRIDGE_MESSAGE_TYPES, BridgeEnvelopeSchema, PAYLOAD_SCHEMAS } from './bridge';

/**
 * Conformance against shared/bridge: the JSON Schemas, the Zod schemas in this package and
 * the Swift decoders (BridgeConformanceTests.swift) must all accept every valid fixture and
 * reject every invalid one. A disagreement here means the two apps would disagree in production.
 */
const BRIDGE_DIR = join(dirname(fileURLToPath(import.meta.url)), '../../../../../shared/bridge');

type Fixture = Readonly<{ name: string; description: string; envelope: Record<string, unknown> }>;
type Catalogue = { messages: { type: string; payload: string | null }[] };

const readJson = <T>(path: string): T => JSON.parse(readFileSync(path, 'utf8')) as T;

function fixtures(kind: 'valid' | 'invalid'): Fixture[] {
  const dir = join(BRIDGE_DIR, 'fixtures', kind);
  return readdirSync(dir)
    .filter((f) => f.endsWith('.json'))
    .map((f) => ({ name: f, ...readJson<Omit<Fixture, 'name'>>(join(dir, f)) }));
}

const catalogue = readJson<Catalogue>(join(BRIDGE_DIR, 'messages.json'));
const ajv = new Ajv2020({ allErrors: true, strict: false });
const validateEnvelope = ajv.compile(readJson(join(BRIDGE_DIR, 'envelope.schema.json')));
// Several message types share one payload schema (hello_ack and consent_update); compile each file once.
const byFile = new Map(
  [...new Set(catalogue.messages.flatMap((m) => (m.payload ? [m.payload] : [])))].map(
    (file) => [file, ajv.compile(readJson(join(BRIDGE_DIR, 'payloads', file)))] as const,
  ),
);
const payloadValidators = new Map(
  catalogue.messages.flatMap((m) => (m.payload ? [[m.type, byFile.get(m.payload)!] as const] : [])),
);

function jsonSchemaAccepts(envelope: Record<string, unknown>): boolean {
  if (!validateEnvelope(envelope)) return false;
  const validator = payloadValidators.get(envelope.type as string);
  return validator ? Boolean(validator(envelope.payload)) : true;
}

function zodAccepts(envelope: Record<string, unknown>): boolean {
  const parsed = BridgeEnvelopeSchema.safeParse(envelope);
  if (!parsed.success) return false;
  const schema = (PAYLOAD_SCHEMAS as Record<string, { safeParse: (v: unknown) => { success: boolean } }>)[parsed.data.type];
  return schema ? schema.safeParse(parsed.data.payload).success : true;
}

describe('bridge message catalogue', () => {
  it('lists exactly the types the envelope, Zod and the catalogue agree on', () => {
    const envelope = readJson<{ properties: { type: { enum: string[] } } }>(join(BRIDGE_DIR, 'envelope.schema.json'));
    const types = catalogue.messages.map((m) => m.type).sort();
    expect([...BRIDGE_MESSAGE_TYPES].sort()).toEqual(types);
    expect([...envelope.properties.type.enum].sort()).toEqual(types);
  });

  it('has a Zod payload schema for every typed message, and none for untyped ones', () => {
    for (const m of catalogue.messages) {
      expect(Object.hasOwn(PAYLOAD_SCHEMAS, m.type), m.type).toBe(m.payload !== null);
    }
  });
});

describe.each(fixtures('valid'))('valid fixture $name', ({ envelope, description }) => {
  it(`is accepted by JSON Schema and Zod: ${description}`, () => {
    expect(jsonSchemaAccepts(envelope)).toBe(true);
    expect(zodAccepts(envelope)).toBe(true);
  });
});

describe.each(fixtures('invalid'))('invalid fixture $name', ({ envelope, description }) => {
  it(`is rejected by JSON Schema and Zod: ${description}`, () => {
    expect(jsonSchemaAccepts(envelope)).toBe(false);
    expect(zodAccepts(envelope)).toBe(false);
  });
});
