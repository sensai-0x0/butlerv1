import { z } from 'zod';

/** What Butler is doing right now. Paused is derived from settings, not stored here. */
export type Mode = 'listening' | 'building';

export const MAX_TRAIL = 60;
export const MAX_RECORDING = 40;
export const MAX_TRANSITIONS = 50;
export const MIN_PATTERN_COUNT = 2;

export const StepSchema = z.object({
  id: z.string().min(1),
  at: z.number().int().min(0),
  kind: z.enum(['visit', 'click', 'switch-tab', 'switch-window']),
  site: z.string().min(1).max(40),
  /** Structural path pattern, null for sites the user has not granted. */
  path: z.string().max(120).nullable(),
  /** Kind of control clicked ("button", "link"); never text or values. */
  target: z.string().max(24).optional(),
  butlerInitiated: z.boolean().optional(),
});

export type Step = z.infer<typeof StepSchema>;

export type Transition = Readonly<{
  from: string;
  to: string;
  count: number;
  lastAt: number;
}>;

export type PresenceState = Readonly<{
  mode: Mode;
  /** Short rolling trail shown while listening. */
  trail: readonly Step[];
  /** Steps captured while the user is building a workflow. */
  recording: readonly Step[];
  /** Aggregated place-to-place counts; only grows while learning is on. */
  transitions: Readonly<Record<string, Transition>>;
  lastPlaceKey: string | null;
}>;

export const INITIAL_PRESENCE: PresenceState = {
  mode: 'listening',
  trail: [],
  recording: [],
  transitions: {},
  lastPlaceKey: null,
};

export type PresenceEvent =
  | Readonly<{ type: 'set-mode'; mode: Mode }>
  | Readonly<{ type: 'step'; step: Step; learning: boolean }>
  | Readonly<{ type: 'discard-recording' }>
  | Readonly<{ type: 'forget-learning' }>;

export function placeKey(step: Pick<Step, 'site' | 'path'>): string {
  return step.path ? `${step.site} ${step.path}` : step.site;
}

function isNavigation(step: Step): boolean {
  return step.kind !== 'click';
}

function appendBounded<T>(list: readonly T[], item: T, max: number): readonly T[] {
  const next = [...list, item];
  return next.length > max ? next.slice(next.length - max) : next;
}

function pruneTransitions(
  map: Readonly<Record<string, Transition>>,
): Readonly<Record<string, Transition>> {
  const entries = Object.entries(map);
  if (entries.length <= MAX_TRANSITIONS) return map;
  const kept = entries.sort(([, a], [, b]) => b.lastAt - a.lastAt).slice(0, MAX_TRANSITIONS);
  return Object.fromEntries(kept);
}

function recordTransition(state: PresenceState, step: Step, to: string): PresenceState['transitions'] {
  const from = state.lastPlaceKey;
  // "Another site" carries no structure worth learning from.
  if (!from || from === to || !step.path || !from.includes('/')) return state.transitions;
  const key = `${from}\u0000${to}`;
  const prev = state.transitions[key];
  const updated: Transition = {
    from,
    to,
    count: (prev?.count ?? 0) + 1,
    lastAt: step.at,
  };
  return pruneTransitions({ ...state.transitions, [key]: updated });
}

function applyStep(state: PresenceState, step: Step, learning: boolean): PresenceState {
  // Butler must never learn from navigation it caused itself.
  if (step.butlerInitiated) return state;
  const recording =
    state.mode === 'building' ? appendBounded(state.recording, step, MAX_RECORDING) : state.recording;
  if (!isNavigation(step)) return { ...state, recording };

  const to = placeKey(step);
  if (to === state.lastPlaceKey && step.kind === 'visit') return { ...state, recording };
  return {
    ...state,
    recording,
    trail: appendBounded(state.trail, step, MAX_TRAIL),
    transitions: learning ? recordTransition(state, step, to) : state.transitions,
    lastPlaceKey: to,
  };
}

/** Pure reducer for everything Butler shows about the current session. */
export function reducePresence(state: PresenceState, event: PresenceEvent): PresenceState {
  switch (event.type) {
    case 'set-mode':
      if (event.mode === state.mode) return state;
      return { ...state, mode: event.mode, recording: event.mode === 'building' ? [] : state.recording };
    case 'step':
      return applyStep(state, event.step, event.learning);
    case 'discard-recording':
      return { ...state, mode: 'listening', recording: [] };
    case 'forget-learning':
      return { ...state, transitions: {}, trail: [], lastPlaceKey: null };
  }
}

export type Pattern = Readonly<{ from: string; to: string; count: number }>;

/** The strongest repeated place-to-place habits, strongest first. */
export function topPatterns(state: PresenceState, limit = 3): readonly Pattern[] {
  return Object.values(state.transitions)
    .filter((t) => t.count >= MIN_PATTERN_COUNT)
    .sort((a, b) => b.count - a.count || b.lastAt - a.lastAt)
    .slice(0, limit)
    .map(({ from, to, count }) => ({ from, to, count }));
}
