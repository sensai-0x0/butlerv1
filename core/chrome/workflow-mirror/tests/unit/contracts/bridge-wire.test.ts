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
  WorkflowDraftAckPayloadSchema,
  WorkflowDraftPayloadSchema,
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

describe('All 12 BridgeEnvelope payload schemas', () => {
  it('defines a payload schema for every BRIDGE_MESSAGE_TYPES member', () => {
    expect(Object.keys(BRIDGE_PAYLOAD_SCHEMAS).sort()).toEqual([...BRIDGE_MESSAGE_TYPES].sort());
  });

  it('validates all 12 shared valid bridge fixtures with parseTypedBridgePayload', () => {
    const files = readdirSync(VALID_DIR).filter((f) => f.endsWith('.json'));
    expect(files.length).toBe(BRIDGE_MESSAGE_TYPES.length);
    for (const file of files) {
      const raw = JSON.parse(readFileSync(path.join(VALID_DIR, file), 'utf8')) as unknown;
      const env = BridgeEnvelopeSchema.parse(raw);
      expect(() => parseTypedBridgePayload(env)).not.toThrow();
    }
  });

  it('validates per-type edge cases and rejects malformed payloads', () => {
    expect(HelloPayloadSchema.parse({ client: 'chrome-extension' })).toEqual({ client: 'chrome-extension' });
    expect(HelloPayloadSchema.safeParse({}).success).toBe(false);

    expect(
      HelloAckPayloadSchema.parse({ enabled: true, learningEnabled: false, consentGeneration: 2 }),
    ).toBeTruthy();
    expect(HelloAckPayloadSchema.parse({ supportedVersions: [1] })).toBeTruthy();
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

    expect(PreviewDecisionPayloadSchema.parse({ choice: 'open', candidateId: 'c1' })).toBeTruthy();
    expect(PreviewDecisionPayloadSchema.safeParse({ choice: 'approve' }).success).toBe(false);

    expect(ExecuteActionPayloadSchema.parse({ candidateId: 'cand_1' })).toBeTruthy();
    expect(ExecuteActionPayloadSchema.safeParse({ candidateId: '' }).success).toBe(false);

    expect(
      ActionResultPayloadSchema.parse({ candidateId: '', status: 'stale-context', butlerInitiated: true }),
    ).toBeTruthy();
    expect(ActionResultPayloadSchema.safeParse({ status: 'opened' }).success).toBe(false);

    expect(ConsentUpdatePayloadSchema.parse({ enabled: false })).toEqual({ enabled: false });
    expect(ConsentUpdatePayloadSchema.safeParse({}).success).toBe(false);

    expect(HostStatusPayloadSchema.parse({ status: 'mac_not_running' })).toEqual({
      status: 'mac_not_running',
    });
    expect(HostStatusPayloadSchema.safeParse({ status: 'something_else' }).success).toBe(false);

    expect(
      WorkflowDraftPayloadSchema.parse({
        draftId: 'draft_1',
        name: 'Weekly update',
        createdAtMs: 1_764_633_600_000,
        steps: [{ stepId: 's1', at: 0, kind: 'visit', site: 'linear.app', path: '/team/issues' }],
      }),
    ).toBeTruthy();
    expect(WorkflowDraftAckPayloadSchema.parse({ draftId: 'draft_1', status: 'accepted' })).toBeTruthy();
    expect(WorkflowDraftAckPayloadSchema.safeParse({ draftId: 'draft_1', status: 'rejected' }).success).toBe(false);
  });
});
