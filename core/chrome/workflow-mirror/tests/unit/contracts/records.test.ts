import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import {
  ChromeConnectorContractSchema,
  ProjectsRecordSchema,
  ToolMetadataSchema,
} from '@/contracts';

const REPO_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../../../../..');

function readSchema(name: string): { required: string[]; properties: Record<string, unknown> } {
  return JSON.parse(
    readFileSync(path.join(REPO_ROOT, 'shared/schemas', `${name}.schema.json`), 'utf8'),
  ) as { required: string[]; properties: Record<string, unknown> };
}

describe('ProjectsRecordSchema', () => {
  const validRecord = {
    Project: 'Q3 customer onboarding',
    Status: 'In progress' as const,
    'Due date': '2026-12-15',
    'Action items': ['Send contract', 'Schedule kickoff'],
    'Source note': 'Client call — December 1',
    'Last updated': '2026-12-01T12:00:00+10:30',
  };

  it('matches ProjectsRecord.schema.json properties and required keys', () => {
    const schema = readSchema('ProjectsRecord');
    expect(Object.keys(ProjectsRecordSchema.shape).sort()).toEqual(Object.keys(schema.properties).sort());
    const required = Object.entries(ProjectsRecordSchema.shape)
      .filter(([, field]) => !field.isOptional())
      .map(([key]) => key);
    expect(required.sort()).toEqual([...schema.required].sort());
  });

  it('supports string/array/null Action items and strict ISO date/datetime formats', () => {
    expect(ProjectsRecordSchema.parse(validRecord)).toEqual(validRecord);
    expect(
      ProjectsRecordSchema.parse({
        ...validRecord,
        record_id: null,
        Owner: 'Alex',
        Decisions: null,
        Risks: null,
        'Due date': null,
        'Action items': 'Single item',
        'Last updated': '2026-12-01T01:30:00Z',
      }),
    ).toBeTruthy();

    expect(ProjectsRecordSchema.safeParse({ ...validRecord, 'Due date': '2026-13-01' }).success).toBe(false);
    expect(ProjectsRecordSchema.safeParse({ ...validRecord, 'Due date': '12/15/2026' }).success).toBe(false);
    expect(ProjectsRecordSchema.safeParse({ ...validRecord, 'Last updated': 'not-a-date' }).success).toBe(false);
    expect(ProjectsRecordSchema.safeParse({ ...validRecord, Status: 'Done' }).success).toBe(false);
  });
});

describe('ToolMetadataSchema', () => {
  const validTool = {
    name: 'database.update_record',
    connector: 'notion',
    description: 'Update a record in the Notion Projects database',
    input_schema: { type: 'object' },
    output_schema: { type: 'object' },
    risk_level: 'low_risk_write' as const,
    required_permissions: ['activeTab'],
    approval_policy: 'explicit_user_approval',
    retry_policy: { max_attempts: 2, backoff_ms: 500, strategy: 'exponential' },
    timeout: 5000,
    idempotency_behavior: 'idempotency_key_required',
    undo_strategy: 'restore_rollback_snapshot',
    rate_limit: { requests_per_minute: 30, burst: 5 },
    authentication_requirements: ['keychain_token'],
    failure_states: ['unauthorized', 'rate_limited'],
  };

  it('matches ToolMetadata.schema.json properties and required keys', () => {
    const schema = readSchema('ToolMetadata');
    expect(Object.keys(ToolMetadataSchema.shape).sort()).toEqual(Object.keys(schema.properties).sort());
    const required = Object.entries(ToolMetadataSchema.shape)
      .filter(([, field]) => !field.isOptional())
      .map(([key]) => key);
    expect(required.sort()).toEqual([...schema.required].sort());
  });

  it('enforces retry_policy required fields, positive timeout/rate_limit, and strict root', () => {
    expect(ToolMetadataSchema.parse(validTool)).toEqual(validTool);
    expect(ToolMetadataSchema.safeParse({ ...validTool, retry_policy: {} }).success).toBe(false);
    expect(ToolMetadataSchema.safeParse({ ...validTool, timeout: 0 }).success).toBe(false);
    expect(
      ToolMetadataSchema.safeParse({ ...validTool, rate_limit: { requests_per_minute: 0 } }).success,
    ).toBe(false);
    expect(ToolMetadataSchema.parse({ ...validTool, rate_limit: {} })).toBeTruthy();
    expect(ToolMetadataSchema.safeParse({ ...validTool, extra: true }).success).toBe(false);
  });
});

describe('ChromeConnectorContractSchema', () => {
  const validConnector = {
    connector_id: 'notion',
    name: 'Notion',
    version: '1.0.0',
    url_patterns: ['https://www.notion.so/*'],
    capabilities: ['read_page_context', 'stage_draft'],
    preferred_transport: 'api' as const,
    fallback_transport: 'structured_dom' as const,
    write_policy: 'approval_required' as const,
    required_permissions: ['activeTab'],
    data_retention: 'task_only' as const,
  };

  it('matches ChromeConnectorContract.schema.json properties and required keys', () => {
    const schema = readSchema('ChromeConnectorContract');
    expect(Object.keys(ChromeConnectorContractSchema.shape).sort()).toEqual(
      Object.keys(schema.properties).sort(),
    );
    const required = Object.entries(ChromeConnectorContractSchema.shape)
      .filter(([, field]) => !field.isOptional())
      .map(([key]) => key);
    expect(required.sort()).toEqual([...schema.required].sort());
  });

  it('enforces closed write_policy/data_retention enums and non-empty url_patterns', () => {
    expect(ChromeConnectorContractSchema.parse(validConnector)).toEqual(validConnector);
    expect(ChromeConnectorContractSchema.safeParse({ ...validConnector, url_patterns: [] }).success).toBe(
      false,
    );
    expect(ChromeConnectorContractSchema.safeParse({ ...validConnector, url_patterns: [''] }).success).toBe(
      false,
    );
    expect(
      ChromeConnectorContractSchema.safeParse({ ...validConnector, write_policy: 'auto' }).success,
    ).toBe(false);
    expect(
      ChromeConnectorContractSchema.safeParse({ ...validConnector, data_retention: 'persistent' }).success,
    ).toBe(false);
    expect(ChromeConnectorContractSchema.safeParse({ ...validConnector, extra: 1 }).success).toBe(false);
  });
});
