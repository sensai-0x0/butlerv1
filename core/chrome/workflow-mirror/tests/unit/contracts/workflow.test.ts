import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import {
  LearningSignalSchema,
  PlanStepSchema,
  TaskEnvelopeSchema,
  ToolCallSchema,
  WorkflowRunSchema,
  WorkflowSchema,
} from '@/contracts';

const REPO_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../../../../..');

function readSchema(name: string): { required: string[]; properties: Record<string, unknown> } {
  return JSON.parse(
    readFileSync(path.join(REPO_ROOT, 'shared/schemas', `${name}.schema.json`), 'utf8'),
  ) as { required: string[]; properties: Record<string, unknown> };
}

const sampleStep = {
  step_id: 'step_1',
  tool: 'database.update_record',
  purpose: 'Update Q3 customer onboarding status',
  depends_on: ['step_0'],
  inputs: ['art_draft'],
  outputs: ['rec_q3'],
  preconditions: ['database.describe_schema'],
  risk_level: 'low_risk_write' as const,
  approval_required: true,
  retry_policy: {},
  on_failure: 'ask_user' as const,
  status: 'awaiting_approval' as const,
};

const sampleToolCall = {
  call_id: 'call_1',
  run_id: 'run_1',
  step_id: 'step_1',
  tool: 'database.describe_schema',
  connector: 'notion',
  arguments: { database: 'Projects' },
  argument_validation: 'passed' as const,
  risk_level: 'read' as const,
  requires_approval: false,
  approval_status: 'not_required' as const,
  idempotency_key: '',
  result: null,
  error: null,
  started_at: '2026-12-01T12:00:00+10:30',
  completed_at: null,
};

const sampleSignal = {
  signal_id: 'sig_1',
  run_id: 'run_1',
  workflow_id: null,
  step_id: 'step_1',
  field: 'Status',
  model_output: 'In progress',
  user_correction: 'Blocked',
  correction_type: 'edit' as const,
  lesson: 'Keep blocked flag when legal sign-off is pending',
};

describe('PlanStepSchema', () => {
  it('matches PlanStep.schema.json properties and required keys', () => {
    const schema = readSchema('PlanStep');
    expect(Object.keys(PlanStepSchema.shape).sort()).toEqual(Object.keys(schema.properties).sort());
    const required = Object.entries(PlanStepSchema.shape)
      .filter(([, field]) => !field.isOptional())
      .map(([key]) => key);
    expect(required.sort()).toEqual([...schema.required].sort());
  });

  it('accepts empty and loose retry_policy while rejecting negative retry counts and extra root keys', () => {
    expect(PlanStepSchema.parse(sampleStep)).toEqual(sampleStep);
    const customRetry = { ...sampleStep, retry_policy: { max_attempts: 2, backoff_ms: 500, jitter: true } };
    expect(PlanStepSchema.parse(customRetry)).toEqual(customRetry);
    expect(PlanStepSchema.safeParse({ ...sampleStep, retry_policy: { max_attempts: -1 } }).success).toBe(false);
    expect(PlanStepSchema.safeParse({ ...sampleStep, extra: 1 }).success).toBe(false);
  });
});

describe('ToolCallSchema', () => {
  it('matches ToolCall.schema.json properties and required keys', () => {
    const schema = readSchema('ToolCall');
    expect(Object.keys(ToolCallSchema.shape).sort()).toEqual(Object.keys(schema.properties).sort());
    const required = Object.entries(ToolCallSchema.shape)
      .filter(([, field]) => !field.isOptional())
      .map(([key]) => key);
    expect(required.sort()).toEqual([...schema.required].sort());
  });

  it('requires nullable result/error/completed_at keys and supports Z and offset ISO timestamps', () => {
    expect(ToolCallSchema.parse(sampleToolCall)).toEqual(sampleToolCall);
    expect(
      ToolCallSchema.parse({
        ...sampleToolCall,
        rollback_snapshot: { Status: 'In progress' },
        completed_at: '2026-12-01T01:30:05Z',
      }),
    ).toBeTruthy();

    const { result: _omitted, ...missingResult } = sampleToolCall;
    void _omitted;
    expect(ToolCallSchema.safeParse(missingResult).success).toBe(false);
    expect(ToolCallSchema.safeParse({ ...sampleToolCall, started_at: 'not-a-date' }).success).toBe(false);
  });
});

describe('LearningSignalSchema', () => {
  it('matches LearningSignal.schema.json properties and required keys', () => {
    const schema = readSchema('LearningSignal');
    expect(Object.keys(LearningSignalSchema.shape).sort()).toEqual(Object.keys(schema.properties).sort());
    const required = Object.entries(LearningSignalSchema.shape)
      .filter(([, field]) => !field.isOptional())
      .map(([key]) => key);
    expect(required.sort()).toEqual([...schema.required].sort());
  });

  it('requires workflow_id (nullable) while rejecting created_at: null (optional-only)', () => {
    expect(LearningSignalSchema.parse(sampleSignal)).toEqual(sampleSignal);
    expect(
      LearningSignalSchema.parse({ ...sampleSignal, created_at: '2026-12-01T12:00:00Z' }),
    ).toBeTruthy();

    const { workflow_id: _omitted, ...missingWorkflow } = sampleSignal;
    void _omitted;
    expect(LearningSignalSchema.safeParse(missingWorkflow).success).toBe(false);
    expect(LearningSignalSchema.safeParse({ ...sampleSignal, created_at: null }).success).toBe(false);
  });
});

describe('TaskEnvelopeSchema', () => {
  const validTask = {
    task_id: 'task_1',
    schema_version: '1.0',
    intent: 'Meeting note to project update',
    origin: {
      surface: 'chrome' as const,
      app: 'chrome',
      document_id: null,
      url: 'https://www.notion.so/client-call-dec-1',
      selection_range: [0, 42] as [number, number],
    },
    inputs: [
      {
        input_id: 'in_1',
        type: 'text' as const,
        source: 'chrome-selection',
        content_ref: 'sel_1',
        permissions: ['activeTab'],
      },
    ],
    context: {
      project_ref: 'Q3 customer onboarding',
      related_notes: [],
      extraTag: 'ok',
    },
    workflow_id: null,
    plan: [sampleStep],
    status: 'awaiting_approval' as const,
    artifacts: [
      {
        artifact_id: 'art_1',
        kind: 'draft',
        content: null,
        extraProp: true,
      },
    ],
    tool_calls: [sampleToolCall],
    approvals: [
      {
        approval_id: 'app_1',
        step_id: 'step_1',
        status: 'pending' as const,
        decided_at: null,
      },
    ],
    audit: [
      {
        event_id: 'evt_1',
        timestamp: '2026-12-01T12:00:00+10:30',
        event_type: 'plan_proposed',
        actor: 'butler',
      },
    ],
  };

  it('matches TaskEnvelope.schema.json properties and required keys', () => {
    const schema = readSchema('TaskEnvelope');
    expect(Object.keys(TaskEnvelopeSchema.shape).sort()).toEqual(Object.keys(schema.properties).sort());
    const required = Object.entries(TaskEnvelopeSchema.shape)
      .filter(([, field]) => !field.isOptional())
      .map(([key]) => key);
    expect(required.sort()).toEqual([...schema.required].sort());
  });

  it('enforces selection_range 2-tuple, required workflow_id: null, and required artifact content', () => {
    expect(TaskEnvelopeSchema.parse(validTask)).toEqual(validTask);

    const { workflow_id: _omitted, ...missingWf } = validTask;
    void _omitted;
    expect(TaskEnvelopeSchema.safeParse(missingWf).success).toBe(false);

    expect(
      TaskEnvelopeSchema.safeParse({
        ...validTask,
        origin: { ...validTask.origin, selection_range: [0] },
      }).success,
    ).toBe(false);
    expect(
      TaskEnvelopeSchema.safeParse({
        ...validTask,
        origin: { ...validTask.origin, selection_range: [0, 1, 2] },
      }).success,
    ).toBe(false);
    expect(
      TaskEnvelopeSchema.safeParse({
        ...validTask,
        origin: { ...validTask.origin, selection_range: [-1, 2] },
      }).success,
    ).toBe(false);

    expect(
      TaskEnvelopeSchema.safeParse({
        ...validTask,
        artifacts: [{ artifact_id: 'art_2', kind: 'draft' }],
      }).success,
    ).toBe(false);
  });
});

describe('WorkflowSchema & WorkflowRunSchema', () => {
  it('matches Workflow.schema.json and WorkflowRun.schema.json keys and bounds', () => {
    const wfSchema = readSchema('Workflow');
    expect(Object.keys(WorkflowSchema.shape).sort()).toEqual(Object.keys(wfSchema.properties).sort());
    const wfRequired = Object.entries(WorkflowSchema.shape)
      .filter(([, field]) => !field.isOptional())
      .map(([key]) => key);
    expect(wfRequired.sort()).toEqual([...wfSchema.required].sort());

    const runSchema = readSchema('WorkflowRun');
    expect(Object.keys(WorkflowRunSchema.shape).sort()).toEqual(Object.keys(runSchema.properties).sort());
    const runRequired = Object.entries(WorkflowRunSchema.shape)
      .filter(([, field]) => !field.isOptional())
      .map(([key]) => key);
    expect(runRequired.sort()).toEqual([...runSchema.required].sort());

    const validWorkflow = {
      workflow_id: 'wf_meeting_to_project',
      name: 'Meeting note to project update',
      trigger: 'explicit_capture',
      steps: [sampleStep],
      input_schema: { type: 'object' },
      output_schema: { type: 'object' },
      required_permissions: ['activeTab'],
      confidence: 0.92,
      usage_count: 3,
      created_from: 'user_saved' as const,
      version: 1,
    };
    expect(WorkflowSchema.parse(validWorkflow)).toEqual(validWorkflow);
    expect(WorkflowSchema.safeParse({ ...validWorkflow, confidence: 1.01 }).success).toBe(false);
    expect(WorkflowSchema.safeParse({ ...validWorkflow, confidence: -0.01 }).success).toBe(false);
    expect(WorkflowSchema.safeParse({ ...validWorkflow, version: 0 }).success).toBe(false);

    const validRun = {
      run_id: 'run_1',
      task_id: 'task_1',
      workflow_id: null,
      started_at: '2026-12-01T12:00:00Z',
      completed_at: null,
      status: 'running' as const,
      plan: [sampleStep],
      artifacts: [{ artifact_id: 'art_1' }],
      tool_calls: [sampleToolCall],
      user_edits: [sampleSignal],
      outcome: { updated: false },
    };
    expect(WorkflowRunSchema.parse(validRun)).toEqual(validRun);
    expect(WorkflowRunSchema.safeParse({ ...validRun, artifacts: [null] }).success).toBe(false);
  });
});
