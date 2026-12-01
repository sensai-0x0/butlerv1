import { z } from 'zod';
import {
  ApprovalStatusSchema,
  ArgumentValidationStatusSchema,
  CorrectionTypeSchema,
  FailurePolicySchema,
  IsoDateTimeSchema,
  JsonObjectSchema,
  PlanStepStatusSchema,
  RiskLevelSchema,
  TaskApprovalStatusSchema,
  TaskInputTypeSchema,
  TaskOriginSurfaceSchema,
  TaskStatusSchema,
  WorkflowOriginSourceSchema,
} from './primitives';

export const PlanStepRetryPolicySchema = z.looseObject({
  max_attempts: z.int().min(0).optional(),
  backoff_ms: z.int().min(0).optional(),
});
export type PlanStepRetryPolicy = z.infer<typeof PlanStepRetryPolicySchema>;

/** Zod mirror of shared/schemas/PlanStep.schema.json. */
export const PlanStepSchema = z.strictObject({
  step_id: z.string().min(1),
  tool: z.string().min(1),
  purpose: z.string().min(1),
  depends_on: z.array(z.string()),
  inputs: z.array(z.string()),
  outputs: z.array(z.string()),
  preconditions: z.array(z.string()),
  risk_level: RiskLevelSchema,
  approval_required: z.boolean(),
  retry_policy: PlanStepRetryPolicySchema,
  on_failure: FailurePolicySchema,
  status: PlanStepStatusSchema,
});
export type PlanStep = z.infer<typeof PlanStepSchema>;

/** Zod mirror of shared/schemas/ToolCall.schema.json. */
export const ToolCallSchema = z.strictObject({
  call_id: z.string().min(1),
  run_id: z.string().min(1),
  step_id: z.string().min(1),
  tool: z.string().min(1),
  connector: z.string().min(1),
  arguments: JsonObjectSchema,
  argument_validation: ArgumentValidationStatusSchema,
  risk_level: RiskLevelSchema,
  requires_approval: z.boolean(),
  approval_status: ApprovalStatusSchema,
  idempotency_key: z.string(),
  rollback_snapshot: JsonObjectSchema.nullable().optional(),
  result: JsonObjectSchema.nullable(),
  error: JsonObjectSchema.nullable(),
  started_at: IsoDateTimeSchema,
  completed_at: IsoDateTimeSchema.nullable(),
});
export type ToolCall = z.infer<typeof ToolCallSchema>;

/** Zod mirror of shared/schemas/LearningSignal.schema.json. */
export const LearningSignalSchema = z.strictObject({
  signal_id: z.string().min(1),
  run_id: z.string().min(1),
  workflow_id: z.string().nullable(),
  step_id: z.string().min(1),
  field: z.string(),
  model_output: z.string(),
  user_correction: z.string(),
  correction_type: CorrectionTypeSchema,
  lesson: z.string(),
  created_at: IsoDateTimeSchema.optional(),
});
export type LearningSignal = z.infer<typeof LearningSignalSchema>;

export const TaskOriginSchema = z.strictObject({
  surface: TaskOriginSurfaceSchema,
  app: z.string().min(1),
  document_id: z.string().nullable().optional(),
  url: z.string().nullable().optional(),
  selection_range: z.tuple([z.int().min(0), z.int().min(0)]).nullable().optional(),
});
export type TaskOrigin = z.infer<typeof TaskOriginSchema>;

export const TaskInputSchema = z.strictObject({
  input_id: z.string().min(1),
  type: TaskInputTypeSchema,
  source: z.string(),
  content_ref: z.string(),
  permissions: z.array(z.string()),
});
export type TaskInput = z.infer<typeof TaskInputSchema>;

export const TaskContextSchema = z.looseObject({
  project_ref: z.string().nullable().optional(),
  related_notes: z.array(z.string()).optional(),
  recent_llm_threads: z.array(z.string()).optional(),
  user_preferences: JsonObjectSchema.optional(),
});
export type TaskContext = z.infer<typeof TaskContextSchema>;

export const TaskArtifactSchema = z.looseObject({
  artifact_id: z.string(),
  kind: z.string(),
  content: z.json(),
  source_refs: z.array(JsonObjectSchema).optional(),
});
export type TaskArtifact = z.infer<typeof TaskArtifactSchema>;

export const TaskApprovalSchema = z.strictObject({
  approval_id: z.string(),
  step_id: z.string(),
  status: TaskApprovalStatusSchema,
  decided_at: IsoDateTimeSchema.nullable(),
  scope_note: z.string().nullable().optional(),
});
export type TaskApproval = z.infer<typeof TaskApprovalSchema>;

export const AuditEventSchema = z.looseObject({
  event_id: z.string(),
  timestamp: IsoDateTimeSchema,
  event_type: z.string(),
  actor: z.string().optional(),
  summary: z.string().optional(),
});
export type AuditEvent = z.infer<typeof AuditEventSchema>;

/** Zod mirror of shared/schemas/TaskEnvelope.schema.json. */
export const TaskEnvelopeSchema = z.strictObject({
  task_id: z.string().min(1),
  schema_version: z.string().min(1),
  intent: z.string().min(1),
  origin: TaskOriginSchema,
  inputs: z.array(TaskInputSchema),
  context: TaskContextSchema,
  workflow_id: z.string().nullable(),
  plan: z.array(PlanStepSchema),
  status: TaskStatusSchema,
  artifacts: z.array(TaskArtifactSchema),
  tool_calls: z.array(ToolCallSchema),
  approvals: z.array(TaskApprovalSchema),
  audit: z.array(AuditEventSchema),
});
export type TaskEnvelope = z.infer<typeof TaskEnvelopeSchema>;

/** Zod mirror of shared/schemas/Workflow.schema.json. */
export const WorkflowSchema = z.strictObject({
  workflow_id: z.string().min(1),
  name: z.string().min(1),
  trigger: z.string().min(1),
  steps: z.array(PlanStepSchema),
  input_schema: JsonObjectSchema,
  output_schema: JsonObjectSchema,
  required_permissions: z.array(z.string()),
  confidence: z.number().min(0).max(1),
  usage_count: z.int().min(0),
  created_from: WorkflowOriginSourceSchema,
  version: z.int().min(1),
});
export type Workflow = z.infer<typeof WorkflowSchema>;

/** Zod mirror of shared/schemas/WorkflowRun.schema.json. */
export const WorkflowRunSchema = z.strictObject({
  run_id: z.string().min(1),
  task_id: z.string().min(1),
  workflow_id: z.string().nullable(),
  started_at: IsoDateTimeSchema,
  completed_at: IsoDateTimeSchema.nullable(),
  status: TaskStatusSchema,
  plan: z.array(PlanStepSchema),
  artifacts: z.array(JsonObjectSchema),
  tool_calls: z.array(ToolCallSchema),
  user_edits: z.array(LearningSignalSchema),
  outcome: JsonObjectSchema,
});
export type WorkflowRun = z.infer<typeof WorkflowRunSchema>;
