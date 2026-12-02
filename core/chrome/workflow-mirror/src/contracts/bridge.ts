import { z } from 'zod';
import {
  CandidateEvidenceSchema,
  CandidateSchema,
  OpenResultSchema,
  type Candidate,
  type OpenResult,
} from './candidate';
import { CandidateActionSchema, CandidateTargetKindSchema } from './primitives';
import { SourceSnapshotSchema } from './snapshots';

/** Zod mirror of shared/bridge/envelope.schema.json and shared/bridge/payloads/*.schema.json. */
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
  /** Chrome -> Mac: a saved Building-mode recording. */
  'workflow_draft',
  /** Mac -> Chrome: accepted or rejected acknowledgement for a workflow_draft. */
  'workflow_draft_ack',
  /** Chrome -> Mac: revisioned snapshot of runs and mode. Site and workflow names only. */
  'activity_sync',
  /** Chrome -> Mac: explicitly open Active Reflection, optionally for a draft. */
  'active_reflection_open',
  /** Mac -> Chrome: Active Reflection opened, or no window can show it. */
  'active_reflection_ack',
  /** Mac -> Chrome: a workflow version the user saved. ID, name and version only. */
  'workflow_saved',
] as const;

export const HelloPayloadSchema = z
  .object({
    client: z.enum(['chrome-extension', 'vscode-extension', 'macos-host']),
  })
  .strict();

export const HelloAckPayloadSchema = z
  .object({
    enabled: z.boolean().optional(),
    learningEnabled: z.boolean().optional(),
    consentGeneration: z.number().int().min(0).optional(),
    supportedVersions: z.array(z.number().int().min(1)).min(1).optional(),
  })
  .strict()
  .refine(
    (v) =>
      v.supportedVersions !== undefined ||
      (v.enabled !== undefined && v.learningEnabled !== undefined && v.consentGeneration !== undefined),
    { message: 'HelloAck requires either consent triplet or supportedVersions' },
  );

export const ContextEventPayloadSchema = z
  .object({
    rootKey: z.string().min(1),
    contextKey: z.string().min(1),
    origin: z.string().min(1).optional(),
    normalizedPath: z.string().optional(),
    domVersion: z.number().int().min(0),
    isFocused: z.boolean(),
    selectionText: z.string().optional(),
    noteText: z.string().optional(),
    url: z.string().min(1).optional(),
  })
  .strict();

export const CandidateOfferPayloadSchema = z
  .object({
    candidateId: z.string().min(1),
    targetSummary: z.string().min(1),
    targetKind: CandidateTargetKindSchema,
    targetRef: z.string().min(1),
    reason: z.string().min(1),
    expiresAtMs: z.number().int().min(0),
    allowedAction: CandidateActionSchema,
  })
  .strict();

/** Alias matching Stage 0.2 flattened wire contract naming. */
export const FlattenedCandidateOfferPayloadSchema = CandidateOfferPayloadSchema;
export type FlattenedCandidateOfferPayload = z.infer<typeof FlattenedCandidateOfferPayloadSchema>;

/** Dual-shape helper accepting either canonical Candidate or flattened wire CandidateOfferPayload. */
export const CandidateOfferInputSchema = z.union([CandidateSchema, FlattenedCandidateOfferPayloadSchema]);
export type CandidateOfferInput = z.infer<typeof CandidateOfferInputSchema>;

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

export function normalizeCandidateOffer(payload: Candidate | FlattenedCandidateOfferPayload): NormalizedCandidateOffer {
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

export const CandidateClearPayloadSchema = z
  .object({
    reason: z.string().min(1),
  })
  .strict();

export const PreviewDecisionPayloadSchema = z
  .object({
    choice: z.enum(['open', 'dismiss', 'cancel']),
    candidateId: z.string().min(1).optional(),
  })
  .strict();

export const ExecuteActionPayloadSchema = z
  .object({
    candidateId: z.string().min(1),
  })
  .strict();

export const ActionResultPayloadSchema = z
  .object({
    candidateId: z.string(),
    status: z.enum(['opened', 'stale-context', 'missing-target', 'rejected-target', 'open-failed']),
    butlerInitiated: z.boolean(),
  })
  .strict();

export const ConsentUpdatePayloadSchema = z
  .object({
    enabled: z.boolean().optional(),
    learningEnabled: z.boolean().optional(),
    consentGeneration: z.number().int().min(0).optional(),
  })
  .strict()
  .refine((v) => v.enabled !== undefined || v.learningEnabled !== undefined || v.consentGeneration !== undefined, {
    message: 'ConsentUpdate requires at least one field',
  });

export const HostStatusPayloadSchema = z
  .object({
    status: z.enum(['mac_not_running']),
  })
  .strict();

export const BrowserStepSchema = z
  .object({
    stepId: z.string().min(1).max(64),
    at: z.number().int().min(0),
    kind: z.enum(['visit', 'click', 'switch-tab', 'switch-window']),
    site: z.string().min(1).max(40),
    path: z.string().max(120).nullable(),
    target: z.string().min(1).max(24).optional(),
  })
  .strict();

export const WorkflowDraftPayloadSchema = z
  .object({
    draftId: z.string().min(1).max(64),
    name: z.string().min(1).max(60),
    createdAtMs: z.number().int().min(0),
    steps: z.array(BrowserStepSchema).min(1).max(40),
  })
  .strict();

export const WorkflowDraftAckPayloadSchema = z
  .object({
    draftId: z.string().min(1).max(64),
    status: z.enum(['accepted', 'rejected']),
    reason: z.enum(['invalid_payload', 'paused', 'storage_failed']).optional(),
  })
  .strict()
  .refine((v) => (v.status === 'rejected') === (v.reason !== undefined), {
    message: 'WorkflowDraftAck requires reason iff status is rejected',
  });

/** One run of related browsing, named when the recognizer is confident. Never URLs. */
export const ActivityRunSchema = z
  .object({
    startedAt: z.number().int().min(0),
    endedAt: z.number().int().min(0),
    live: z.boolean(),
    stepCount: z.number().int().min(1),
    sites: z.array(z.string()).max(8),
    workflow: z
      .object({ id: z.string(), name: z.string(), confidence: z.number().min(0).max(1) })
      .strict()
      .nullable(),
  })
  .strict();

export const ActiveReflectionOpenPayloadSchema = z
  .object({
    draftId: z.string().min(1).max(64).optional(),
  })
  .strict();

export const ActiveReflectionAckPayloadSchema = z
  .object({
    status: z.enum(['opened', 'unavailable']),
    draftId: z.string().min(1).max(64).optional(),
  })
  .strict();

export const WorkflowSavedPayloadSchema = z
  .object({
    workflowId: z.string().min(1).max(64),
    name: z.string().min(1).max(60),
    version: z.number().int().min(1),
  })
  .strict();

/**
 * Chrome -> Mac. `revision` increases within one Chrome session; the Mac drops anything not
 * newer and resets on `hello`. Runs are always empty while Butler is paused.
 */
export const ActivitySyncPayloadSchema = z
  .object({
    revision: z.number().int().min(0),
    enabled: z.boolean(),
    mode: z.enum(['listening', 'building']),
    recordingSteps: z.number().int().min(0),
    runs: z.array(ActivityRunSchema).max(8),
  })
  .strict();

/** Pre-envelope status frame emitted by legacy butler-bridge-host when bridge.sock is unavailable. */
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
  workflow_draft: WorkflowDraftPayloadSchema,
  workflow_draft_ack: WorkflowDraftAckPayloadSchema,
  activity_sync: ActivitySyncPayloadSchema,
  active_reflection_open: ActiveReflectionOpenPayloadSchema,
  active_reflection_ack: ActiveReflectionAckPayloadSchema,
  workflow_saved: WorkflowSavedPayloadSchema,
} as const;

const ENVELOPE_HEADER_SHAPE = {
  protocolVersion: z.literal(1),
  msgId: z.string().min(1),
  sourceClient: z.enum(['chrome', 'vscode', 'macos']),
  generation: z.number().int().min(0),
  sentAtMs: z.number().int().min(0),
  butlerInitiated: z.boolean().optional(),
  inReplyTo: z.string().min(1).optional(),
} as const;

/** Structural mirror of BridgeEnvelope.schema.json properties and required top-level keys. */
export const BridgeEnvelopeBaseSchema = z
  .object({
    ...ENVELOPE_HEADER_SHAPE,
    type: z.enum(BRIDGE_MESSAGE_TYPES),
    payload: z.record(z.string(), z.unknown()),
  })
  .strict();

function variantFor<T extends keyof typeof BRIDGE_PAYLOAD_SCHEMAS>(
  type: T,
  payload: (typeof BRIDGE_PAYLOAD_SCHEMAS)[T],
) {
  return z
    .object({
      ...ENVELOPE_HEADER_SHAPE,
      type: z.literal(type),
      payload,
    })
    .strict();
}

export const BridgeEnvelopeSchema = z.discriminatedUnion('type', [
  variantFor('hello', HelloPayloadSchema),
  variantFor('hello_ack', HelloAckPayloadSchema),
  variantFor('context_event', ContextEventPayloadSchema),
  variantFor('candidate_offer', CandidateOfferPayloadSchema),
  variantFor('candidate_clear', CandidateClearPayloadSchema),
  variantFor('preview_decision', PreviewDecisionPayloadSchema),
  variantFor('execute_action', ExecuteActionPayloadSchema),
  variantFor('action_result', ActionResultPayloadSchema),
  variantFor('consent_update', ConsentUpdatePayloadSchema),
  variantFor('host_status', HostStatusPayloadSchema),
  variantFor('workflow_draft', WorkflowDraftPayloadSchema),
  variantFor('workflow_draft_ack', WorkflowDraftAckPayloadSchema),
  variantFor('activity_sync', ActivitySyncPayloadSchema),
  variantFor('active_reflection_open', ActiveReflectionOpenPayloadSchema),
  variantFor('active_reflection_ack', ActiveReflectionAckPayloadSchema),
  variantFor('workflow_saved', WorkflowSavedPayloadSchema),
]);

export type BridgeEnvelope = z.infer<typeof BridgeEnvelopeSchema>;
export type BridgeMessageType = BridgeEnvelope['type'];
export type HelloPayload = z.infer<typeof HelloPayloadSchema>;
export type HelloAckPayload = z.infer<typeof HelloAckPayloadSchema>;
export type ContextEventPayload = z.infer<typeof ContextEventPayloadSchema>;
export type CandidateOfferPayload = z.infer<typeof CandidateOfferPayloadSchema>;
export type CandidateClearPayload = z.infer<typeof CandidateClearPayloadSchema>;
export type PreviewDecisionPayload = z.infer<typeof PreviewDecisionPayloadSchema>;
export type ExecuteActionPayload = z.infer<typeof ExecuteActionPayloadSchema>;
export type ActionResultPayload = z.infer<typeof ActionResultPayloadSchema>;
export type ConsentUpdatePayload = z.infer<typeof ConsentUpdatePayloadSchema>;
export type HostStatusPayload = z.infer<typeof HostStatusPayloadSchema>;
export type WorkflowDraftPayload = z.infer<typeof WorkflowDraftPayloadSchema>;
export type WorkflowDraftAckPayload = z.infer<typeof WorkflowDraftAckPayloadSchema>;
export type ActivitySyncPayload = z.infer<typeof ActivitySyncPayloadSchema>;
export type ActiveReflectionOpenPayload = z.infer<typeof ActiveReflectionOpenPayloadSchema>;
export type ActiveReflectionAckPayload = z.infer<typeof ActiveReflectionAckPayloadSchema>;
export type WorkflowSavedPayload = z.infer<typeof WorkflowSavedPayloadSchema>;

export type BridgePayloadByType = {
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
  workflow_draft: WorkflowDraftPayload;
  workflow_draft_ack: WorkflowDraftAckPayload;
  activity_sync: ActivitySyncPayload;
  active_reflection_open: ActiveReflectionOpenPayload;
  active_reflection_ack: ActiveReflectionAckPayload;
  workflow_saved: WorkflowSavedPayload;
};

export type TypedBridgePayloadMap = BridgePayloadByType;

export const NATIVE_HOST_NAME = 'com.metacogna.butler.bridge';

export function makeEnvelope<T extends BridgeMessageType>(
  type: T,
  payload: BridgePayloadByType[T],
  generation: number,
  nowMs: number,
  butlerInitiated?: boolean,
  inReplyTo?: string,
): Extract<BridgeEnvelope, { type: T }> {
  return {
    protocolVersion: 1,
    msgId: crypto.randomUUID(),
    sourceClient: 'chrome',
    generation,
    sentAtMs: nowMs,
    type,
    ...(butlerInitiated === undefined ? {} : { butlerInitiated }),
    ...(inReplyTo === undefined ? {} : { inReplyTo }),
    payload,
  } as Extract<BridgeEnvelope, { type: T }>;
}

export function parseTypedBridgePayload<T extends BridgeMessageType>(
  envelope: Extract<BridgeEnvelope, { type: T }>,
): BridgePayloadByType[T] {
  const schema = BRIDGE_PAYLOAD_SCHEMAS[envelope.type];
  return schema.parse(envelope.payload) as BridgePayloadByType[T];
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
    generation: envelope.generation,
    status: payload.status,
    butlerInitiated: payload.butlerInitiated,
  });
}
