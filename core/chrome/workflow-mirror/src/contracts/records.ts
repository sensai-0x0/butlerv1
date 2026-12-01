import { z } from 'zod';
import {
  ConnectorDataRetentionSchema,
  ConnectorFallbackTransportSchema,
  ConnectorTransportSchema,
  ConnectorWritePolicySchema,
  IsoDateSchema,
  IsoDateTimeSchema,
  JsonObjectSchema,
  ProjectsRecordStatusSchema,
  RiskLevelSchema,
} from './primitives';

/** Zod mirror of shared/schemas/ProjectsRecord.schema.json. */
export const ProjectsRecordSchema = z.strictObject({
  record_id: z.string().nullable().optional(),
  Project: z.string().min(1),
  Status: ProjectsRecordStatusSchema,
  Owner: z.string().nullable().optional(),
  'Due date': IsoDateSchema.nullable().optional(),
  Decisions: z.string().nullable().optional(),
  Risks: z.string().nullable().optional(),
  'Action items': z.union([z.array(z.string()), z.string()]).nullable().optional(),
  'Source note': z.string().min(1),
  'Last updated': IsoDateTimeSchema,
});
export type ProjectsRecord = z.infer<typeof ProjectsRecordSchema>;

export const ToolMetadataRetryPolicySchema = z.looseObject({
  max_attempts: z.int().min(0),
  backoff_ms: z.int().min(0),
});
export type ToolMetadataRetryPolicy = z.infer<typeof ToolMetadataRetryPolicySchema>;

export const ToolMetadataRateLimitSchema = z.looseObject({
  requests_per_minute: z.int().min(1).optional(),
});
export type ToolMetadataRateLimit = z.infer<typeof ToolMetadataRateLimitSchema>;

/** Zod mirror of shared/schemas/ToolMetadata.schema.json. */
export const ToolMetadataSchema = z.strictObject({
  name: z.string().min(1),
  connector: z.string().min(1),
  description: z.string().min(1),
  input_schema: JsonObjectSchema,
  output_schema: JsonObjectSchema,
  risk_level: RiskLevelSchema,
  required_permissions: z.array(z.string()),
  approval_policy: z.string().min(1),
  retry_policy: ToolMetadataRetryPolicySchema,
  timeout: z.int().min(1),
  idempotency_behavior: z.string().min(1),
  undo_strategy: z.string().min(1),
  rate_limit: ToolMetadataRateLimitSchema,
  authentication_requirements: z.array(z.string()),
  failure_states: z.array(z.string()),
});
export type ToolMetadata = z.infer<typeof ToolMetadataSchema>;

/** Zod mirror of shared/schemas/ChromeConnectorContract.schema.json. */
export const ChromeConnectorContractSchema = z.strictObject({
  connector_id: z.string().min(1),
  name: z.string().min(1),
  version: z.string().min(1),
  url_patterns: z.array(z.string().min(1)).min(1),
  capabilities: z.array(z.string().min(1)),
  preferred_transport: ConnectorTransportSchema,
  fallback_transport: ConnectorFallbackTransportSchema,
  write_policy: ConnectorWritePolicySchema,
  required_permissions: z.array(z.string()),
  data_retention: ConnectorDataRetentionSchema,
});
export type ChromeConnectorContract = z.infer<typeof ChromeConnectorContractSchema>;
