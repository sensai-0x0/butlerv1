import { browser } from 'wxt/browser';
import { createStore, type StoreApi } from 'zustand/vanilla';
import { z } from 'zod';
import { log } from '@/lib/log';
import { DEFAULT_SETTINGS, parseSettings, type Settings } from '@/core/settings';
import {
  INITIAL_PRESENCE,
  StepSchema,
  reducePresence,
  type PresenceEvent,
  type PresenceState,
  type Step,
} from '@/core/presence';

const SETTINGS_KEY = 'butler:settings';
const PRESENCE_KEY = 'butler:presence';
const DRAFTS_KEY = 'butler:drafts';
export const MAX_DRAFTS = 20;

export const DraftSchema = z.object({
  id: z.string(),
  name: z.string(),
  createdAt: z.number(),
  steps: z.array(StepSchema),
  recognizedWorkflowId: z.string().nullable().default(null),
  /** When Butler for Mac accepted it. Null means it is still in the outbox. */
  syncedAtMs: z.number().nullable().default(null),
  /** The Mac refused it as invalid; it stays saved here but is never resent. */
  rejected: z.boolean().default(false),
});
export type Draft = z.infer<typeof DraftSchema>;

const PresenceSnapshotSchema = z.object({
  mode: z.enum(['listening', 'building']),
  trail: z.array(StepSchema),
  recording: z.array(StepSchema),
  transitions: z.record(
    z.string(),
    z.object({ from: z.string(), to: z.string(), count: z.number(), lastAt: z.number() }),
  ),
  lastPlaceKey: z.string().nullable(),
});

export type StoreSnapshot = Readonly<{
  settings: Settings;
  presence: PresenceState;
  drafts: readonly Draft[];
}>;

const INITIAL: StoreSnapshot = { settings: DEFAULT_SETTINGS, presence: INITIAL_PRESENCE, drafts: [] };

type Area = 'local' | 'session';

/**
 * Single owner of extension state, held in a vanilla Zustand store. Every change is a
 * new immutable snapshot; persistence is a subscriber, never inline in the reducers.
 * Settings and drafts live in `storage.local`; session presence in `storage.session`
 * so it survives service-worker sleep but is gone when the browser closes.
 */
export class Store {
  private readonly api: StoreApi<StoreSnapshot> = createStore<StoreSnapshot>()(() => INITIAL);
  private writeChain: Promise<void> = Promise.resolve();

  get current(): StoreSnapshot {
    return this.api.getState();
  }

  async load(): Promise<void> {
    try {
      const local = await browser.storage.local.get([SETTINGS_KEY, DRAFTS_KEY]);
      const session = await browser.storage.session.get(PRESENCE_KEY);
      const presence = PresenceSnapshotSchema.safeParse(session[PRESENCE_KEY]);
      const drafts = z.array(DraftSchema).safeParse(local[DRAFTS_KEY] ?? []);
      if (!presence.success && session[PRESENCE_KEY] !== undefined) log.warn('stored presence rejected');
      if (!drafts.success) log.warn('stored drafts rejected');
      this.api.setState(
        {
          settings: parseSettings(local[SETTINGS_KEY]),
          presence: presence.success ? presence.data : INITIAL_PRESENCE,
          drafts: drafts.success ? drafts.data : [],
        },
        true,
      );
    } catch (error) {
      log.error('store.load failed; starting from defaults', error);
    }
    this.api.subscribe((next, prev) => this.persist(next, prev));
  }

  subscribe(listener: (snapshot: StoreSnapshot) => void): () => void {
    return this.api.subscribe((next) => listener(next));
  }

  setSettings(settings: Settings): void {
    if (settings !== this.current.settings) this.api.setState({ settings });
  }

  dispatch(event: PresenceEvent): void {
    const presence = reducePresence(this.current.presence, event);
    if (presence !== this.current.presence) this.api.setState({ presence });
  }

  saveDraft(name: string, steps: readonly Step[], recognizedWorkflowId: string | null, nowMs: number): Draft {
    const draft: Draft = {
      id: crypto.randomUUID(),
      name,
      createdAt: nowMs,
      steps: [...steps],
      recognizedWorkflowId,
      syncedAtMs: null,
      rejected: false,
    };
    this.api.setState({ drafts: [draft, ...this.current.drafts].slice(0, MAX_DRAFTS) });
    return draft;
  }

  markDraftSynced(draftId: string, nowMs: number): void {
    const drafts = this.current.drafts.map((d) => (d.id === draftId ? { ...d, syncedAtMs: nowMs } : d));
    this.api.setState({ drafts });
  }

  markDraftRejected(draftId: string): void {
    const drafts = this.current.drafts.map((d) => (d.id === draftId ? { ...d, rejected: true } : d));
    this.api.setState({ drafts });
  }

  /** The outbox: saved, not yet accepted, and not refused as invalid. */
  unsyncedDrafts(): readonly Draft[] {
    return this.current.drafts.filter((d) => d.syncedAtMs === null && !d.rejected);
  }

  private persist(next: StoreSnapshot, prev: StoreSnapshot): void {
    if (next.settings !== prev.settings) this.write('local', { [SETTINGS_KEY]: next.settings });
    if (next.drafts !== prev.drafts) this.write('local', { [DRAFTS_KEY]: next.drafts });
    if (next.presence !== prev.presence) this.write('session', { [PRESENCE_KEY]: next.presence });
  }

  private write(area: Area, payload: Record<string, unknown>): void {
    // Serialise writes so a slow write can never land after a newer one.
    this.writeChain = this.writeChain
      .then(() => browser.storage[area].set(payload))
      .catch((error: unknown) => log.error(`store write to ${area} failed`, error));
  }
}
