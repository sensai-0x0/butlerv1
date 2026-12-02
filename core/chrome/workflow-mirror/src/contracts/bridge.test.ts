import { readFileSync, readdirSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import {
  BRIDGE_MESSAGE_TYPES,
  BRIDGE_PAYLOAD_SCHEMAS,
  BridgeEnvelopeBaseSchema,
  BridgeEnvelopeSchema,
  NATIVE_HOST_NAME,
  makeEnvelope,
} from './bridge';

/** Shared cross-runtime vectors; the Swift suite (BridgeContractTests.swift) loads the same files. */
const REPO_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../../../..');
const FIXTURES = path.join(REPO_ROOT, 'shared/bridge/fixtures');
const SCHEMA_PATH = path.join(REPO_ROOT, 'shared/bridge/envelope.schema.json');

type JsonSchema = {
  required: string[];
  properties: Record<string, { enum?: string[] }>;
};

function readJson(file: string): unknown {
  return JSON.parse(readFileSync(file, 'utf8')) as unknown;
}

function fixtures(kind: 'valid' | 'invalid' | 'invalid-payload'): Array<[string, unknown]> {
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

  it.each(fixtures('invalid-payload'))('rejects invalid-payload/%s', (_name, envelope) => {
    expect(BridgeEnvelopeSchema.safeParse(envelope).success).toBe(false);
  });
});

describe('Zod mirror matches BridgeEnvelope.schema.json', () => {
  it('uses the same message type enum', () => {
    expect([...BRIDGE_MESSAGE_TYPES].sort()).toEqual([...(schema.properties.type?.enum ?? [])].sort());
  });

  it('uses the same sourceClient enum', () => {
    expect(BridgeEnvelopeBaseSchema.shape.sourceClient.options.slice().sort()).toEqual(
      [...(schema.properties.sourceClient?.enum ?? [])].sort(),
    );
  });

  it('declares the same properties and required keys', () => {
    expect(Object.keys(BridgeEnvelopeBaseSchema.shape).sort()).toEqual(Object.keys(schema.properties).sort());
    const required = Object.entries(BridgeEnvelopeBaseSchema.shape)
      .filter(([, field]) => !field.isOptional())
      .map(([key]) => key);
    expect(required.sort()).toEqual([...schema.required].sort());
  });
});

const PAYLOAD_SCHEMA_NAMES: Record<(typeof BRIDGE_MESSAGE_TYPES)[number], string> = {
  hello: 'Hello.schema.json',
  hello_ack: 'HelloAck.schema.json',
  context_event: 'ContextEvent.schema.json',
  candidate_offer: 'CandidateOffer.schema.json',
  candidate_clear: 'CandidateClear.schema.json',
  preview_decision: 'PreviewDecision.schema.json',
  execute_action: 'ExecuteAction.schema.json',
  action_result: 'ActionResult.schema.json',
  consent_update: 'ConsentUpdate.schema.json',
  host_status: 'HostStatus.schema.json',
  workflow_draft: 'WorkflowDraft.schema.json',
  workflow_draft_ack: 'WorkflowDraftAck.schema.json',
  activity_sync: 'ActivitySync.schema.json',
  active_reflection_open: 'ActiveReflectionOpen.schema.json',
  active_reflection_ack: 'ActiveReflectionAck.schema.json',
  workflow_saved: 'WorkflowSaved.schema.json',
};

describe('Per-type payload Zod schemas match shared/bridge/payloads/*.schema.json', () => {
  it.each(BRIDGE_MESSAGE_TYPES)('%s payload properties align with its JSON Schema', (type) => {
    const schemaPath = path.join(REPO_ROOT, 'shared/bridge/payloads', PAYLOAD_SCHEMA_NAMES[type]);
    const payloadSchema = readJson(schemaPath) as { additionalProperties?: boolean; properties: Record<string, unknown> };
    expect(payloadSchema.additionalProperties).toBe(false);
    const zodShape = (BRIDGE_PAYLOAD_SCHEMAS[type] as unknown as { shape: Record<string, unknown> }).shape;
    expect(Object.keys(zodShape).sort()).toEqual(Object.keys(payloadSchema.properties).sort());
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

  it('omits butlerInitiated and inReplyTo unless given, matching the Swift encoder', () => {
    const base = makeEnvelope(
      'context_event',
      { rootKey: 'chrome', contextKey: 'tab', domVersion: 1, isFocused: true },
      0,
      0,
    );
    expect('butlerInitiated' in base).toBe(false);
    expect('inReplyTo' in base).toBe(false);
    expect(
      makeEnvelope(
        'context_event',
        { rootKey: 'chrome', contextKey: 'tab', domVersion: 1, isFocused: true },
        0,
        0,
        true,
        'req_1',
      ),
    ).toMatchObject({ butlerInitiated: true, inReplyTo: 'req_1' });
  });

  it('targets the host name registered by the Mac app', () => {
    expect(NATIVE_HOST_NAME).toBe('com.metacogna.butler.bridge');
  });
});
