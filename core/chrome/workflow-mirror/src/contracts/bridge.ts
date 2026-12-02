import { z } from 'zod';
import { RunViewSchema } from '@/core/runs';
import { MacConsentSchema } from '@/core/settings';

/** Zod mirror of shared/bridge (envelope.schema.json + payloads/). bridge.conformance.test.ts keeps them in step. */
export const BRIDGE_MESSAGE_TYPES = [
  'hello',
  'hello_ack',
  'context_event',
  'candidate_offer',
  'candidate_clear',
  'preview_decision',
  'execute_action',
  'action_result',
  'consent_update',
  'activity_sync',
  'workflow_saved',
  'workflow_ack',
] as const;

export const BridgeEnvelopeSchema = z
  .object({
    protocolVersion: z.literal(1),
    msgId: z.string().min(1),
    sourceClient: z.enum(['chrome', 'vscode', 'macos']),
    generation: z.number().int().min(0),
    sentAtMs: z.number().int().min(0),
    type: z.enum(BRIDGE_MESSAGE_TYPES),
    butlerInitiated: z.boolean().optional(),
    payload: z.record(z.string(), z.unknown()),
  })
  .strict();

export type BridgeEnvelope = z.infer<typeof BridgeEnvelopeSchema>;
export type BridgeMessageType = BridgeEnvelope['type'];

export const NATIVE_HOST_NAME = 'com.metacogna.butler.bridge';

/* ---- Typed payloads. Every payload is validated on send and on receipt. ---- */

/** Chrome → Mac: what Butler sees right now. Site names and workflow names only, never URLs. */
export const ActivitySyncPayloadSchema = z
  .object({
    /** Monotonic per extension session; the Mac ignores anything older than it has seen. */
    revision: z.number().int().min(0),
    enabled: z.boolean(),
    mode: z.enum(['listening', 'building']),
    recordingSteps: z.number().int().min(0),
    runs: z.array(RunViewSchema.omit({ id: true })).max(8),
  })
  .strict();

export const SavedStepSchema = z
  .object({
    kind: z.enum(['visit', 'click', 'switch-tab', 'switch-window']),
    site: z.string().min(1).max(40),
    /** Readable place such as "GitHub pull request"; no ids or paths. */
    place: z.string().min(1).max(80),
  })
  .strict();

/** Chrome → Mac: a workflow the user recorded and named. The Mac owns the library. */
export const WorkflowSavedPayloadSchema = z
  .object({
    draftId: z.string().min(1),
    name: z.string().trim().min(1).max(60),
    recognizedWorkflowId: z.string().nullable(),
    createdAtMs: z.number().int().min(0),
    steps: z.array(SavedStepSchema).min(1).max(40),
  })
  .strict();

/** Mac → Chrome: the library stored (or refused) a saved workflow. */
export const WorkflowAckPayloadSchema = z
  .object({ draftId: z.string().min(1), status: z.enum(['saved', 'rejected']) })
  .strict();

export const PAYLOAD_SCHEMAS = {
  hello_ack: MacConsentSchema,
  consent_update: MacConsentSchema,
  activity_sync: ActivitySyncPayloadSchema,
  workflow_saved: WorkflowSavedPayloadSchema,
  workflow_ack: WorkflowAckPayloadSchema,
} as const;

export type ActivitySyncPayload = z.infer<typeof ActivitySyncPayloadSchema>;
export type WorkflowSavedPayload = z.infer<typeof WorkflowSavedPayloadSchema>;
export type WorkflowAckPayload = z.infer<typeof WorkflowAckPayloadSchema>;

export function makeEnvelope(
  type: BridgeMessageType,
  payload: Record<string, unknown>,
  generation: number,
  nowMs: number,
  butlerInitiated?: boolean,
): BridgeEnvelope {
  return {
    protocolVersion: 1,
    msgId: crypto.randomUUID(),
    sourceClient: 'chrome',
    generation,
    sentAtMs: nowMs,
    type,
    ...(butlerInitiated === undefined ? {} : { butlerInitiated }),
    payload,
  };
}
