import { z } from 'zod';

export const RISK_LEVELS = ['read', 'low_risk_write', 'high_risk_write'] as const;
export const RiskLevelSchema = z.enum(RISK_LEVELS);
export type RiskLevel = z.infer<typeof RiskLevelSchema>;

export const TASK_STATUSES = [
  'draft',
  'awaiting_approval',
  'running',
  'blocked',
  'completed',
  'failed',
  'cancelled',
] as const;
export const TaskStatusSchema = z.enum(TASK_STATUSES);
export type TaskStatus = z.infer<typeof TaskStatusSchema>;

export const PLAN_STEP_STATUSES = [
  'pending',
  'ready',
  'running',
  'awaiting_approval',
  'completed',
  'failed',
  'skipped',
] as const;
export const PlanStepStatusSchema = z.enum(PLAN_STEP_STATUSES);
export type PlanStepStatus = z.infer<typeof PlanStepStatusSchema>;

export const FAILURE_POLICIES = ['retry', 'ask_user', 'skip', 'abort'] as const;
export const FailurePolicySchema = z.enum(FAILURE_POLICIES);
export type FailurePolicy = z.infer<typeof FailurePolicySchema>;

export const ARGUMENT_VALIDATION_STATUSES = ['passed', 'failed'] as const;
export const ArgumentValidationStatusSchema = z.enum(ARGUMENT_VALIDATION_STATUSES);
export type ArgumentValidationStatus = z.infer<typeof ArgumentValidationStatusSchema>;

export const APPROVAL_STATUSES = ['not_required', 'pending', 'approved', 'rejected', 'expired'] as const;
export const ApprovalStatusSchema = z.enum(APPROVAL_STATUSES);
export type ApprovalStatus = z.infer<typeof ApprovalStatusSchema>;

export const TASK_APPROVAL_STATUSES = ['pending', 'approved', 'rejected', 'expired'] as const;
export const TaskApprovalStatusSchema = z.enum(TASK_APPROVAL_STATUSES);
export type TaskApprovalStatus = z.infer<typeof TaskApprovalStatusSchema>;

export const CORRECTION_TYPES = [
  'accept',
  'edit',
  'reject',
  'reorder',
  'remove_step',
  'add_step',
] as const;
export const CorrectionTypeSchema = z.enum(CORRECTION_TYPES);
export type CorrectionType = z.infer<typeof CorrectionTypeSchema>;

export const WORKFLOW_ORIGIN_SOURCES = ['user_saved', 'inferred'] as const;
export const WorkflowOriginSourceSchema = z.enum(WORKFLOW_ORIGIN_SOURCES);
export type WorkflowOriginSource = z.infer<typeof WorkflowOriginSourceSchema>;

export const TASK_ORIGIN_SURFACES = ['chrome', 'macos', 'shortcuts', 'api'] as const;
export const TaskOriginSurfaceSchema = z.enum(TASK_ORIGIN_SURFACES);
export type TaskOriginSurface = z.infer<typeof TaskOriginSurfaceSchema>;

export const TASK_INPUT_TYPES = ['text', 'file', 'url', 'database_record', 'screenshot'] as const;
export const TaskInputTypeSchema = z.enum(TASK_INPUT_TYPES);
export type TaskInputType = z.infer<typeof TaskInputTypeSchema>;

export const CANDIDATE_TARGET_KINDS = [
  'workflow',
  'existing_file',
  'browser_tab',
  'database_record',
  'note',
] as const;
export const CandidateTargetKindSchema = z.enum(CANDIDATE_TARGET_KINDS);
export type CandidateTargetKind = z.infer<typeof CandidateTargetKindSchema>;

export const CANDIDATE_ACTIONS = [
  'open-existing-file',
  'open-workflow-console',
  'focus-tab',
  'open-allowlisted-url',
  'stage-draft',
] as const;
export const CandidateActionSchema = z.enum(CANDIDATE_ACTIONS);
export type CandidateAction = z.infer<typeof CandidateActionSchema>;

export const OPEN_RESULT_STATUSES = [
  'opened',
  'stale-context',
  'missing-target',
  'rejected-target',
  'open-failed',
] as const;
export const OpenResultStatusSchema = z.enum(OPEN_RESULT_STATUSES);
export type OpenResultStatus = z.infer<typeof OpenResultStatusSchema>;

export const PROJECTS_RECORD_STATUSES = [
  'Not started',
  'In progress',
  'Blocked',
  'Completed',
] as const;
export const ProjectsRecordStatusSchema = z.enum(PROJECTS_RECORD_STATUSES);
export type ProjectsRecordStatus = z.infer<typeof ProjectsRecordStatusSchema>;

export const CONNECTOR_TRANSPORTS = ['api', 'structured_dom'] as const;
export const ConnectorTransportSchema = z.enum(CONNECTOR_TRANSPORTS);
export type ConnectorTransport = z.infer<typeof ConnectorTransportSchema>;

export const CONNECTOR_FALLBACK_TRANSPORTS = ['none', 'structured_dom'] as const;
export const ConnectorFallbackTransportSchema = z.enum(CONNECTOR_FALLBACK_TRANSPORTS);
export type ConnectorFallbackTransport = z.infer<typeof ConnectorFallbackTransportSchema>;

export const CONNECTOR_WRITE_POLICIES = ['approval_required'] as const;
export const ConnectorWritePolicySchema = z.enum(CONNECTOR_WRITE_POLICIES);
export type ConnectorWritePolicy = z.infer<typeof ConnectorWritePolicySchema>;

export const CONNECTOR_DATA_RETENTIONS = ['task_only'] as const;
export const ConnectorDataRetentionSchema = z.enum(CONNECTOR_DATA_RETENTIONS);
export type ConnectorDataRetention = z.infer<typeof ConnectorDataRetentionSchema>;

export const BRIDGE_SOURCE_CLIENTS = ['chrome', 'vscode', 'macos'] as const;
export const BridgeSourceClientSchema = z.enum(BRIDGE_SOURCE_CLIENTS);
export type BridgeSourceClient = z.infer<typeof BridgeSourceClientSchema>;

export const IsoDateTimeSchema = z.iso.datetime({ offset: true });
export const IsoDateSchema = z.iso.date();
export const JsonObjectSchema = z.record(z.string(), z.unknown());
export type JsonObject = z.infer<typeof JsonObjectSchema>;
