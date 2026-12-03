import { readFileSync, readdirSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import { WorkflowDraftAckPayloadSchema, WorkflowDraftPayloadSchema } from './bridge';

/**
 * Payload-level vectors for workflow_draft / workflow_draft_ack, shared with the Swift suite
 * (core/macos/Tests/ButlerMacHostTests/WorkflowDraftBridgeTests.swift).
 */
const REPO_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../../../..');
const FIXTURES = path.join(REPO_ROOT, 'shared/bridge/fixtures');

function fixtures(set: 'workflow-draft' | 'workflow-draft-ack', kind: 'valid' | 'invalid'): Array<[string, unknown]> {
  const dir = path.join(FIXTURES, set, kind);
  return readdirSync(dir)
    .filter((f) => f.endsWith('.json'))
    .sort()
    .map((f) => [f, JSON.parse(readFileSync(path.join(dir, f), 'utf8')) as unknown]);
}

describe('workflow_draft payload (shared fixtures)', () => {
  it('has the same fixture counts the Swift suite expects', () => {
    expect(fixtures('workflow-draft', 'valid')).toHaveLength(3);
    expect(fixtures('workflow-draft', 'invalid')).toHaveLength(10);
    expect(fixtures('workflow-draft-ack', 'invalid')).toHaveLength(4);
  });

  it.each(fixtures('workflow-draft', 'valid'))('accepts valid/%s unchanged', (_name, payload) => {
    expect(WorkflowDraftPayloadSchema.parse(payload)).toEqual(payload);
  });

  it.each(fixtures('workflow-draft', 'invalid'))('rejects invalid/%s', (_name, payload) => {
    expect(WorkflowDraftPayloadSchema.safeParse(payload).success).toBe(false);
  });
});

describe('workflow_draft_ack payload (shared fixtures)', () => {
  it.each(fixtures('workflow-draft-ack', 'valid'))('accepts valid/%s unchanged', (_name, payload) => {
    expect(WorkflowDraftAckPayloadSchema.parse(payload)).toEqual(payload);
  });

  it.each(fixtures('workflow-draft-ack', 'invalid'))('rejects invalid/%s', (_name, payload) => {
    expect(WorkflowDraftAckPayloadSchema.safeParse(payload).success).toBe(false);
  });
});
