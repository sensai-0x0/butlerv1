import { log } from '@/lib/log';
import { placeLabel } from '@/core/labels';
import {
  WorkflowAckPayloadSchema,
  type ActivitySyncPayload,
  type WorkflowSavedPayload,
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

export function toSavedPayload(draft: Draft): WorkflowSavedPayload {
  return {
    draftId: draft.id,
    name: draft.name,
    recognizedWorkflowId: draft.recognizedWorkflowId,
    createdAtMs: draft.createdAt,
    steps: draft.steps.map((s) => ({ kind: s.kind, site: s.site, place: placeLabel(s.site, s.path) })),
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
 * - activity: a debounced, revisioned snapshot of runs and mode (latest wins on the Mac);
 * - saved workflows: an outbox of drafts, resent on every reconnect until acknowledged.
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

  sendDraft(draft: Draft): void {
    this.bridge.send('workflow_saved', toSavedPayload(draft));
  }

  handleAck(payload: unknown): void {
    const ack = WorkflowAckPayloadSchema.safeParse(payload);
    if (!ack.success) {
      log.warn('bridge workflow_ack rejected');
      return;
    }
    if (ack.data.status === 'saved') this.store.markDraftSynced(ack.data.draftId, Date.now());
    else log.warn('Mac refused a saved workflow');
  }

  private flushOutbox(): void {
    this.store.unsyncedDrafts().forEach((draft) => this.sendDraft(draft));
  }

  private sendActivityNow(): void {
    this.revision += 1;
    this.bridge.send('activity_sync', toActivityPayload(this.activity(), this.revision));
  }
}
