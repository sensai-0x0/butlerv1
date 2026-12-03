import { describe, expect, it, vi } from 'vitest';

vi.mock('wxt/browser', () => ({ browser: {} }));
vi.mock('@/lib/log', () => ({ log: { warn: vi.fn(), error: vi.fn() } }));

import { ActivitySyncPayloadSchema, WorkflowDraftPayloadSchema } from '@/contracts/bridge';
import type { RunView } from '@/core/runs';
import { MacSync, toActivityPayload, toDraftPayload } from './sync';
import type { Draft, Store } from './store';
import type { BridgeClient } from './bridge';

const run: RunView = {
  id: 'r1',
  startedAt: 1,
  endedAt: 2,
  live: true,
  stepCount: 3,
  sites: ['Linear', 'Claude'],
  workflow: { id: 'wf_005', name: 'Bug triage', confidence: 0.97 },
};

const draft: Draft = {
  id: 'd1',
  name: 'Triage',
  createdAt: 10,
  recognizedWorkflowId: 'wf_005',
  syncedAtMs: null,
  rejected: false,
  steps: [
    { id: 's1', at: 1, kind: 'visit', site: 'GitHub', path: '/:owner/:repo/pull/:id' },
    { id: 's2', at: 2, kind: 'click', site: 'GitHub', path: '/:owner/:repo/pull/:id', target: 'button' },
  ],
};

describe('toActivityPayload', () => {
  it('produces a payload the bridge contract accepts, without run ids', () => {
    const payload = toActivityPayload({ enabled: true, mode: 'listening', recordingSteps: 0, runs: [run] }, 4);
    expect(ActivitySyncPayloadSchema.parse(payload).runs[0]?.workflow?.name).toBe('Bug triage');
    expect(payload.runs[0]).not.toHaveProperty('id');
  });

  it('sends no runs while Butler is paused', () => {
    const payload = toActivityPayload({ enabled: false, mode: 'listening', recordingSteps: 0, runs: [run] }, 1);
    expect(payload.runs).toEqual([]);
  });
});

describe('toDraftPayload', () => {
  it('produces a workflow_draft the contract accepts, carrying structural paths only', () => {
    const payload = WorkflowDraftPayloadSchema.parse(toDraftPayload(draft));
    expect(payload.steps.map((s) => s.stepId)).toEqual(['s1', 's2']);
    expect(payload.steps[1]?.target).toBe('button');
    expect(payload).not.toHaveProperty('recognizedWorkflowId');
  });
});

describe('MacSync outbox', () => {
  function harness(drafts: readonly Draft[] = [draft]) {
    const sent: string[] = [];
    const store = {
      markDraftSynced: vi.fn(),
      markDraftRejected: vi.fn(),
      unsyncedDrafts: () => drafts,
    } as unknown as Store;
    const bridge = {
      status: 'connected',
      send: (type: string) => {
        sent.push(type);
        return true;
      },
    } as unknown as BridgeClient;
    const sync = new MacSync(bridge, store, () => ({ enabled: true, mode: 'listening', recordingSteps: 0, runs: [] }));
    return { sync, store, sent };
  }

  it('resends queued drafts and a fresh activity snapshot on connect', () => {
    const { sync, sent } = harness();
    sync.onConnected();
    expect(sent).toEqual(['workflow_draft', 'activity_sync']);
  });

  it('clears a draft only when the Mac accepts it', () => {
    const { sync, store } = harness();
    sync.handleAck({ draftId: 'd1', status: 'accepted' });
    expect(store.markDraftSynced).toHaveBeenCalledWith('d1', expect.any(Number));
  });

  it('keeps a draft queued when the Mac is paused, and drops it when invalid', () => {
    const { sync, store } = harness();
    sync.handleAck({ draftId: 'd1', status: 'rejected', reason: 'paused' });
    expect(store.markDraftSynced).not.toHaveBeenCalled();
    expect(store.markDraftRejected).not.toHaveBeenCalled();
    sync.handleAck({ draftId: 'd1', status: 'rejected', reason: 'invalid_payload' });
    expect(store.markDraftRejected).toHaveBeenCalledWith('d1');
  });

  it('retires a draft that can never satisfy the contract instead of resending it forever', () => {
    const broken: Draft = { ...draft, id: 'd2', name: '' };
    const { sync, store, sent } = harness([broken, draft]);
    sync.onConnected();
    expect(store.markDraftRejected).toHaveBeenCalledWith('d2');
    expect(sent).toEqual(['workflow_draft', 'activity_sync']);
  });

  it('ignores a malformed acknowledgement', () => {
    const { sync, store } = harness();
    sync.handleAck({ draftId: 'd1', status: 'rejected' });
    expect(store.markDraftSynced).not.toHaveBeenCalled();
    expect(store.markDraftRejected).not.toHaveBeenCalled();
  });
});
