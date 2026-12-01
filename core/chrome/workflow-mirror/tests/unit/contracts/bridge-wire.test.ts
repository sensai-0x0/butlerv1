import { readFileSync, readdirSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import {
  ActionResultPayloadSchema,
  BRIDGE_MESSAGE_TYPES,
  BRIDGE_PAYLOAD_SCHEMAS,
  BridgeEnvelopeSchema,
  BridgeHostErrorFrameSchema,
  CandidateClearPayloadSchema,
  ConsentUpdatePayloadSchema,
  ContextEventPayloadSchema,
  ExecuteActionPayloadSchema,
  HelloAckPayloadSchema,
  HelloPayloadSchema,
  HostStatusPayloadSchema,
  MacHostUnavailableFrameSchema,
  PreviewDecisionPayloadSchema,
  parseTypedBridgePayload,
} from '@/contracts';

const REPO_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../../../../..');
const VALID_DIR = path.join(REPO_ROOT, 'shared/schemas/fixtures/bridge/valid');

describe('Pre-envelope MacHostUnavailableFrame & BridgeHostErrorFrame', () => {
  it('accepts mac_host_unavailable status frame which BridgeEnvelopeSchema rejects', () => {
    const frame = { protocolVersion: 1, status: 'mac_host_unavailable' };
    expect(MacHostUnavailableFrameSchema.parse(frame)).toEqual(frame);
    expect(BridgeHostErrorFrameSchema.parse(frame)).toEqual(frame);
    expect(BridgeEnvelopeSchema.safeParse(frame).success).toBe(false);
  });

  it('accepts socket error statuses and rejects unknown statuses or extra keys', () => {
    expect(
      BridgeHostErrorFrameSchema.parse({ protocolVersion: 1, status: 'socket_create_failed' }),
    ).toEqual({ protocolVersion: 1, status: 'socket_create_failed' });
    expect(
      BridgeHostErrorFrameSchema.parse({ protocolVersion: 1, status: 'socket_path_too_long' }),
    ).toEqual({ protocolVersion: 1, status: 'socket_path_too_long' });

    expect(MacHostUnavailableFrameSchema.safeParse({ protocolVersion: 2, status: 'mac_host_unavailable' }).success).toBe(false);
    expect(BridgeHostErrorFrameSchema.safeParse({ protocolVersion: 1, status: 'unknown_err' }).success).toBe(false);
    expect(
      MacHostUnavailableFrameSchema.safeParse({
        protocolVersion: 1,
        status: 'mac_host_unavailable',
        extra: true,
      }).success,
    ).toBe(false);
  });
});

describe('All 10 BridgeEnvelope payload schemas', () => {
  it('defines a payload schema for every BRIDGE_MESSAGE_TYPES member', () => {
    expect(Object.keys(BRIDGE_PAYLOAD_SCHEMAS).sort()).toEqual([...BRIDGE_MESSAGE_TYPES].sort());
  });

  it('validates all 10 shared valid bridge fixtures with parseTypedBridgePayload', () => {
    const files = readdirSync(VALID_DIR).filter((f) => f.endsWith('.json'));
    expect(files.length).toBe(10);
    for (const file of files) {
      const raw = JSON.parse(readFileSync(path.join(VALID_DIR, file), 'utf8')) as unknown;
      const env = BridgeEnvelopeSchema.parse(raw);
      expect(() => parseTypedBridgePayload(env)).not.toThrow();
    }
  });

  it('validates per-type edge cases and rejects malformed payloads', () => {
    expect(HelloPayloadSchema.parse({})).toEqual({});
    expect(HelloPayloadSchema.parse({ client: 'chrome-extension', clientVersion: '0.1.0' })).toBeTruthy();

    expect(
      HelloAckPayloadSchema.parse({ enabled: true, learningEnabled: false, consentGeneration: 2 }),
    ).toBeTruthy();
    expect(HelloAckPayloadSchema.safeParse({ enabled: true }).success).toBe(false);

    expect(
      ContextEventPayloadSchema.parse({
        rootKey: 'chrome',
        contextKey: 'tab',
        origin: 'https://linear.app',
        normalizedPath: '/team/issue',
        domVersion: 1,
        isFocused: true,
      }),
    ).toBeTruthy();
    expect(ContextEventPayloadSchema.safeParse({ rootKey: '' }).success).toBe(false);

    expect(CandidateClearPayloadSchema.parse({ reason: 'expired' })).toEqual({ reason: 'expired' });
    expect(CandidateClearPayloadSchema.safeParse({ reason: '' }).success).toBe(false);

    expect(PreviewDecisionPayloadSchema.parse({ choice: 'open', candidateId: 'c1', generation: 1 })).toBeTruthy();
    expect(PreviewDecisionPayloadSchema.safeParse({ choice: 'approve' }).success).toBe(false);

    expect(ExecuteActionPayloadSchema.parse({ candidateId: 'cand_1', butlerInitiated: true })).toBeTruthy();
    expect(ExecuteActionPayloadSchema.safeParse({ candidateId: '' }).success).toBe(false);

    expect(ActionResultPayloadSchema.parse({ candidateId: '', status: 'stale-context' })).toBeTruthy();
    expect(ActionResultPayloadSchema.safeParse({ status: 'opened' }).success).toBe(false);

    expect(ConsentUpdatePayloadSchema.parse({ enabled: false })).toEqual({ enabled: false });
    expect(ConsentUpdatePayloadSchema.safeParse({}).success).toBe(false);

    expect(HostStatusPayloadSchema.parse({ status: 'mac_not_running' })).toEqual({
      status: 'mac_not_running',
    });
    expect(HostStatusPayloadSchema.safeParse({ status: 'something_else' }).success).toBe(false);
  });
});
