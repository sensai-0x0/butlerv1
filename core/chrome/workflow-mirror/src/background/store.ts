import { browser } from 'wxt/browser';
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

const DraftSchema = z.object({
  id: z.string(),
  name: z.string(),
  createdAt: z.number(),
  steps: z.array(StepSchema),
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

type Listener = (snapshot: StoreSnapshot) => void;

/**
 * Single owner of extension state. Settings and drafts persist in `storage.local`;
 * session presence lives in `storage.session` so it survives service-worker sleep
 * but is gone when the browser closes.
 */
export class Store {
  private snapshot: StoreSnapshot = {
    settings: DEFAULT_SETTINGS,
    presence: INITIAL_PRESENCE,
    drafts: [],
  };
  private readonly listeners = new Set<Listener>();
  private writeChain: Promise<void> = Promise.resolve();

  get current(): StoreSnapshot {
    return this.snapshot;
  }

  async load(): Promise<void> {
    try {
      const local = await browser.storage.local.get([SETTINGS_KEY, DRAFTS_KEY]);
      const session = await browser.storage.session.get(PRESENCE_KEY);
      const presence = PresenceSnapshotSchema.safeParse(session[PRESENCE_KEY]);
      const drafts = z.array(DraftSchema).safeParse(local[DRAFTS_KEY] ?? []);
      this.snapshot = {
        settings: parseSettings(local[SETTINGS_KEY]),
        presence: presence.success ? presence.data : INITIAL_PRESENCE,
        drafts: drafts.success ? drafts.data : [],
      };
    } catch (error) {
      log.error('store.load failed; starting from defaults', error);
    }
  }

  subscribe(listener: Listener): () => void {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  }

  setSettings(settings: Settings): void {
    if (settings === this.snapshot.settings) return;
    this.commit({ ...this.snapshot, settings }, { [SETTINGS_KEY]: settings }, 'local');
  }

  dispatch(event: PresenceEvent): void {
    const presence = reducePresence(this.snapshot.presence, event);
    if (presence === this.snapshot.presence) return;
    this.commit({ ...this.snapshot, presence }, { [PRESENCE_KEY]: presence }, 'session');
  }

  saveDraft(name: string, steps: readonly Step[], nowMs: number): void {
    const draft: Draft = { id: crypto.randomUUID(), name, createdAt: nowMs, steps: [...steps] };
    const drafts = [draft, ...this.snapshot.drafts].slice(0, MAX_DRAFTS);
    this.commit({ ...this.snapshot, drafts }, { [DRAFTS_KEY]: drafts }, 'local');
  }

  private commit(next: StoreSnapshot, write: Record<string, unknown>, area: 'local' | 'session'): void {
    this.snapshot = next;
    // Serialise writes so a slow write can never land after a newer one.
    this.writeChain = this.writeChain
      .then(() => browser.storage[area].set(write))
      .catch((error: unknown) => log.error(`store write to ${area} failed`, error));
    this.listeners.forEach((listener) => listener(next));
  }
}
