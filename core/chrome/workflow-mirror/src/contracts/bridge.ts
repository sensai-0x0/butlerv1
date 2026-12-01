import { z } from 'zod';
import {
  CandidateEvidenceSchema,
  CandidateSchema,
  OpenResultSchema,
  type OpenResult,
} from './candidate';
import {
  BridgeSourceClientSchema,
  CandidateActionSchema,
  CandidateTargetKindSchema,
  JsonObjectSchema,
  OpenResultStatusSchema,
} from './primitives';
import { SourceSnapshotSchema } from './snapshots';
import { TaskEnvelopeSchema, WorkflowRunSchema } from './workflow';

/** Zod mirror of shared/schemas/BridgeEnvelope.schema.json. */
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
  /** Sent by butler-bridge-host itself when it can't reach Butler for Mac. */
  'host_status',
] as const;

export const BridgeEnvelopeSchema = z.strictObject({
  protocolVersion: z.literal(1),
  msgId: z.string().min(1),
  sourceClient: BridgeSourceClientSchema,
  generation: z.int().min(0),
  sentAtMs: z.int().min(0),
  type: z.enum(BRIDGE_MESSAGE_TYPES),
  butlerInitiated: z.boolean().optional(),
  payload: JsonObjectSchema,
});

export type BridgeEnvelope = z.infer<typeof BridgeEnvelopeSchema>;
export type BridgeMessageType = BridgeEnvelope['type'];

export const NATIVE_HOST_NAME = 'com.metacogna.butler.bridge';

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

/** Pre-envelope status frame emitted by butler-bridge-host when bridge.sock is unavailable. */
export const MacHostUnavailableFrameSchema = z.strictObject({
  protocolVersion: z.literal(1),
  status: z.literal('mac_host_unavailable'),
});
export type MacHostUnavailableFrame = z.infer<typeof MacHostUnavailableFrameSchema>;

export const BRIDGE_HOST_ERROR_STATUSES = [
  'mac_host_unavailable',
  'socket_create_failed',
  'socket_path_too_long',
] as const;

export const BridgeHostErrorFrameSchema = z.strictObject({
  protocolVersion: z.literal(1),
  status: z.enum(BRIDGE_HOST_ERROR_STATUSES),
});
export type BridgeHostErrorFrame = z.infer<typeof BridgeHostErrorFrameSchema>;

/** Flattened candidate_offer payload emitted by BridgeServerActor.swift. */
export const FlattenedCandidateOfferPayloadSchema = z.strictObject({
  candidateId: z.string().min(1),
  targetSummary: z.string().min(1),
  targetKind: CandidateTargetKindSchema,
  targetRef: z.string().min(1),
  reason: z.string().min(1),
  expiresAtMs: z.int().min(0),
  allowedAction: CandidateActionSchema,
});
export type FlattenedCandidateOfferPayload = z.infer<typeof FlattenedCandidateOfferPayloadSchema>;

/** Dual-shape candidate_offer payload supporting both canonical Candidate and Swift flattened wire shape. */
export const CandidateOfferPayloadSchema = z.union([
  CandidateSchema,
  FlattenedCandidateOfferPayloadSchema,
]);
export type CandidateOfferPayload = z.infer<typeof CandidateOfferPayloadSchema>;

export const NormalizedCandidateOfferSchema = z.strictObject({
  candidateId: z.string().min(1),
  targetSummary: z.string().min(1),
  targetKind: CandidateTargetKindSchema,
  targetRef: z.string().min(1),
  reason: z.string().min(1),
  expiresAtMs: z.int().min(0),
  allowedAction: CandidateActionSchema,
  source: SourceSnapshotSchema.optional(),
  evidence: CandidateEvidenceSchema.optional(),
});
export type NormalizedCandidateOffer = z.infer<typeof NormalizedCandidateOfferSchema>;

export function normalizeCandidateOffer(payload: CandidateOfferPayload): NormalizedCandidateOffer {
  if ('candidateId' in payload) {
    return {
      candidateId: payload.candidateId,
      targetSummary: payload.targetSummary,
      targetKind: payload.targetKind,
      targetRef: payload.targetRef,
      reason: payload.reason,
      expiresAtMs: payload.expiresAtMs,
      allowedAction: payload.allowedAction,
    };
  }
  return {
    candidateId: payload.id,
    targetSummary: payload.targetSummary,
    targetKind: payload.targetKind,
    targetRef: payload.targetRef,
    reason: payload.evidence.reason,
    expiresAtMs: payload.expiresAtMs,
    allowedAction: payload.action,
    source: payload.source,
    evidence: payload.evidence,
  };
}

export const HelloPayloadSchema = z.strictObject({
  client: z.string().min(1).optional(),
  clientVersion: z.string().min(1).optional(),
});
export type HelloPayload = z.infer<typeof HelloPayloadSchema>;

export const HelloAckPayloadSchema = z.strictObject({
  enabled: z.boolean(),
  learningEnabled: z.boolean(),
  consentGeneration: z.int().min(0),
});
export type HelloAckPayload = z.infer<typeof HelloAckPayloadSchema>;

export const ContextEventPayloadSchema = z.strictObject({
  rootKey: z.string().min(1),
  contextKey: z.string().min(1),
  origin: z.string().nullable().optional(),
  normalizedPath: z.string().nullable().optional(),
  domVersion: z.int().min(0).nullable().optional(),
  isFocused: z.boolean().optional(),
  url: z.string().nullable().optional(),
  selectionText: z.string().nullable().optional(),
  noteText: z.string().nullable().optional(),
  tabId: z.int().min(0).nullable().optional(),
  windowId: z.int().min(0).nullable().optional(),
  generation: z.int().min(0).optional(),
  capturedAtMs: z.int().min(0).optional(),
  taskEnvelope: TaskEnvelopeSchema.optional(),
});
export type ContextEventPayload = z.infer<typeof ContextEventPayloadSchema>;

export const CandidateClearPayloadSchema = z.strictObject({
  reason: z.string().min(1),
  candidateId: z.string().min(1).optional(),
  generation: z.int().min(0).optional(),
});
export type CandidateClearPayload = z.infer<typeof CandidateClearPayloadSchema>;

export const PreviewDecisionPayloadSchema = z.strictObject({
  choice: z.enum(['open', 'dismiss', 'cancel']),
  candidateId: z.string().min(1).optional(),
  generation: z.int().min(0).optional(),
});
export type PreviewDecisionPayload = z.infer<typeof PreviewDecisionPayloadSchema>;

export const ExecuteActionPayloadSchema = z.strictObject({
  candidateId: z.string().min(1),
  action: CandidateActionSchema.optional(),
  targetRef: z.string().min(1).optional(),
  generation: z.int().min(0).optional(),
  tabId: z.int().min(0).optional(),
  draftContent: z.string().optional(),
  taskId: z.string().min(1).optional(),
  stepId: z.string().min(1).optional(),
  task: TaskEnvelopeSchema.optional(),
  butlerInitiated: z.boolean().optional(),
});
export type ExecuteActionPayload = z.infer<typeof ExecuteActionPayloadSchema>;

export const ActionResultPayloadSchema = z.strictObject({
  candidateId: z.string(),
  status: OpenResultStatusSchema,
  generation: z.int().min(0).optional(),
  butlerInitiated: z.boolean().optional(),
  reason: z.string().nullable().optional(),
  taskRun: WorkflowRunSchema.optional(),
});
export type ActionResultPayload = z.infer<typeof ActionResultPayloadSchema>;

export const ConsentUpdatePayloadSchema = z
  .strictObject({
    enabled: z.boolean().optional(),
    learningEnabled: z.boolean().optional(),
    consentGeneration: z.int().min(0).optional(),
  })
  .refine(
    (v) => v.enabled !== undefined || v.learningEnabled !== undefined || v.consentGeneration !== undefined,
    { message: 'consent_update payload must specify at least one field' },
  );
export type ConsentUpdatePayload = z.infer<typeof ConsentUpdatePayloadSchema>;

export const HostStatusPayloadSchema = z.strictObject({
  status: z.literal('mac_not_running'),
});
export type HostStatusPayload = z.infer<typeof HostStatusPayloadSchema>;

export const BRIDGE_PAYLOAD_SCHEMAS = {
  hello: HelloPayloadSchema,
  hello_ack: HelloAckPayloadSchema,
  context_event: ContextEventPayloadSchema,
  candidate_offer: CandidateOfferPayloadSchema,
  candidate_clear: CandidateClearPayloadSchema,
  preview_decision: PreviewDecisionPayloadSchema,
  execute_action: ExecuteActionPayloadSchema,
  action_result: ActionResultPayloadSchema,
  consent_update: ConsentUpdatePayloadSchema,
  host_status: HostStatusPayloadSchema,
} as const;

export type TypedBridgePayloadMap = {
  hello: HelloPayload;
  hello_ack: HelloAckPayload;
  context_event: ContextEventPayload;
  candidate_offer: CandidateOfferPayload;
  candidate_clear: CandidateClearPayload;
  preview_decision: PreviewDecisionPayload;
  execute_action: ExecuteActionPayload;
  action_result: ActionResultPayload;
  consent_update: ConsentUpdatePayload;
  host_status: HostStatusPayload;
};

export function parseTypedBridgePayload<T extends BridgeMessageType>(
  envelope: BridgeEnvelope & { type: T },
): TypedBridgePayloadMap[T] {
  const schema = BRIDGE_PAYLOAD_SCHEMAS[envelope.type];
  return schema.parse(envelope.payload) as TypedBridgePayloadMap[T];
}

/**
 * Hydrates OpenResult from an `action_result` BridgeEnvelope.
 * BridgeServerActor emits `generation` on the outer envelope rather than inside `payload`.
 */
export function toOpenResult(envelope: BridgeEnvelope): OpenResult {
  if (envelope.type !== 'action_result') {
    throw new Error(`Expected action_result envelope, received ${envelope.type}`);
  }
  const payload = ActionResultPayloadSchema.parse(envelope.payload);
  return OpenResultSchema.parse({
    candidateId: payload.candidateId,
    generation: payload.generation ?? envelope.generation,
    status: payload.status,
    ...(payload.butlerInitiated === undefined ? {} : { butlerInitiated: payload.butlerInitiated }),
    ...(payload.reason === undefined ? {} : { reason: payload.reason }),
  });
}
