import { log } from '@/lib/log';
import {
  WorkflowDraftAckPayloadSchema,
  WorkflowDraftPayloadSchema,
  type ActivitySyncPayload,
  type WorkflowDraftPayload,
} from '@/contracts/bridge';
import type { RunView } from '@/core/runs';
import type { BridgeClient } from './bridge';
import type { Draft, Store } from './store';

const ACTIVITY_DEBOUNCE_MS = 400;

export type ActivityInput = Readonly<{
  enabled: boolean;
  mode: 'listening' | 'building';
  recordingSteps: number;
  runs: readonly RunView[];
}>;

/** A saved recording as a `workflow_draft` (shared/bridge/payloads/WorkflowDraft.schema.json). */
export function toDraftPayload(draft: Draft): WorkflowDraftPayload {
  return {
    draftId: draft.id,
    name: draft.name,
    createdAtMs: draft.createdAt,
    steps: draft.steps.map((s) => ({
      stepId: s.id,
      at: s.at,
      kind: s.kind,
      site: s.site,
      path: s.path,
      ...(s.target ? { target: s.target } : {}),
    })),
  };
}

export function toActivityPayload(input: ActivityInput, revision: number): ActivitySyncPayload {
  return {
    revision,
    enabled: input.enabled,
    mode: input.mode,
    recordingSteps: input.recordingSteps,
    // Nothing about runs leaves Chrome while Butler is paused.
    runs: input.enabled
      ? input.runs.map((run) => ({
          startedAt: run.startedAt,
          endedAt: run.endedAt,
          live: run.live,
          stepCount: run.stepCount,
          sites: run.sites,
          workflow: run.workflow,
        }))
      : [],
  };
}

/**
 * Keeps Butler for Mac in step with Chrome over butler-bridge:
 * - activity: a debounced, revisioned `activity_sync` snapshot (latest wins on the Mac);
 * - saved recordings: an outbox of `workflow_draft`s, resent on every reconnect until the Mac
 *   accepts them. A retryable rejection (paused, storage) keeps the draft queued; an
 *   `invalid_payload` rejection takes it out so it is not resent forever.
 */
export class MacSync {
  private revision = 0;
  private timer: ReturnType<typeof setTimeout> | null = null;

  constructor(
    private readonly bridge: BridgeClient,
    private readonly store: Store,
    private readonly activity: () => ActivityInput,
  ) {}

  onConnected(): void {
    this.flushOutbox();
    this.sendActivityNow();
  }

  scheduleActivity(): void {
    if (this.bridge.status !== 'connected') return;
    if (this.timer) clearTimeout(this.timer);
    this.timer = setTimeout(() => {
      this.timer = null;
      this.sendActivityNow();
    }, ACTIVITY_DEBOUNCE_MS);
  }

  /**
   * Sends one saved recording. A draft that can never satisfy the contract (for example one
   * stored before a schema change) is retired here, exactly as an `invalid_payload` ack would,
   * instead of being refused by the bridge and left in the outbox forever.
   */
  sendDraft(draft: Draft): void {
    const payload = toDraftPayload(draft);
    if (!WorkflowDraftPayloadSchema.safeParse(payload).success) {
      log.error('A saved workflow no longer matches the bridge contract; it will not be sent');
      this.store.markDraftRejected(draft.id);
      return;
    }
    this.bridge.send('workflow_draft', payload);
  }

  handleAck(payload: unknown): void {
    const ack = WorkflowDraftAckPayloadSchema.safeParse(payload);
    if (!ack.success) {
      log.warn('bridge workflow_draft_ack rejected');
      return;
    }
    const { draftId, status, reason } = ack.data;
    if (status === 'accepted') {
      this.store.markDraftSynced(draftId, Date.now());
    } else if (reason === 'invalid_payload') {
      log.error('Mac refused a saved workflow as invalid; it will not be resent');
      this.store.markDraftRejected(draftId);
    } else {
      log.warn(`Mac deferred a saved workflow (${reason ?? 'unknown'}); it stays queued`);
    }
  }

  private flushOutbox(): void {
    this.store.unsyncedDrafts().forEach((draft) => this.sendDraft(draft));
  }

  private sendActivityNow(): void {
    this.revision += 1;
    this.bridge.send('activity_sync', toActivityPayload(this.activity(), this.revision));
  }
}
