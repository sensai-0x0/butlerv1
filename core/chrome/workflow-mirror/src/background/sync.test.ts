import { describe, expect, it, vi } from 'vitest';

vi.mock('wxt/browser', () => ({ browser: {} }));

import { ActivitySyncPayloadSchema, WorkflowSavedPayloadSchema } from '@/contracts/bridge';
import type { RunView } from '@/core/runs';
import { toActivityPayload, toSavedPayload } from './sync';
import type { Draft } from './store';

const run: RunView = {
  id: 'r1',
  startedAt: 1,
  endedAt: 2,
  live: true,
  stepCount: 3,
  sites: ['Linear', 'Claude'],
  workflow: { id: 'wf_005', name: 'Bug triage', confidence: 0.97 },
};

describe('toActivityPayload', () => {
  it('produces a payload the bridge contract accepts', () => {
    const payload = toActivityPayload({ enabled: true, mode: 'listening', recordingSteps: 0, runs: [run] }, 4);
    expect(ActivitySyncPayloadSchema.parse(payload).runs[0]?.workflow?.name).toBe('Bug triage');
    expect(payload.runs[0]).not.toHaveProperty('id');
  });

  it('sends no runs while Butler is paused', () => {
    const payload = toActivityPayload({ enabled: false, mode: 'listening', recordingSteps: 0, runs: [run] }, 1);
    expect(payload.runs).toEqual([]);
  });
});

describe('toSavedPayload', () => {
  it('describes steps as readable places, never raw paths', () => {
    const draft: Draft = {
      id: 'd1',
      name: 'Triage',
      createdAt: 10,
      recognizedWorkflowId: 'wf_005',
      syncedAtMs: null,
      steps: [{ id: 's', at: 1, kind: 'visit', site: 'GitHub', path: '/:owner/:repo/pull/:id' }],
    };
    const payload = WorkflowSavedPayloadSchema.parse(toSavedPayload(draft));
    expect(payload.steps[0]).toEqual({ kind: 'visit', site: 'GitHub', place: 'GitHub pull request' });
    expect(JSON.stringify(payload)).not.toContain('/:owner');
  });
});
