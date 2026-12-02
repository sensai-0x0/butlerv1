import { z } from 'zod';
import type { Step } from './presence';
import { SITE_PRESETS } from './sites';
import { recognize, type WorkflowModel } from './workflowModel';

/**
 * Splits the trail into runs (one sitting of related work) and names each run with the
 * workflow recognizer. This is what lets Butler tell "triaging a bug" apart from
 * "reviewing a pull request" instead of showing one undifferentiated trail.
 */

/** A pause longer than this starts a new run. */
export const RUN_GAP_MS = 10 * 60_000;
export const MAX_RUNS = 4;
export const MAX_RUN_SITES = 8;

const ID_BY_NAME: ReadonlyMap<string, string> = new Map(SITE_PRESETS.map((s) => [s.name, s.id]));

/** Strict: an unknown field (say, a URL) is rejected rather than silently stripped. */
export const RunViewSchema = z
  .object({
    id: z.string().min(1),
    startedAt: z.number().int().min(0),
    endedAt: z.number().int().min(0),
    /** True while the user is still inside this run. */
    live: z.boolean(),
    stepCount: z.number().int().min(1),
    /** Display names of sites in order, repeats collapsed. */
    sites: z.array(z.string()).max(MAX_RUN_SITES),
    workflow: z
      .object({ id: z.string(), name: z.string(), confidence: z.number().min(0).max(1) })
      .strict()
      .nullable(),
  })
  .strict();

export type RunView = z.infer<typeof RunViewSchema>;

function collapse(items: readonly string[]): string[] {
  return items.filter((item, i) => i === 0 || items[i - 1] !== item);
}

/** Groups steps into runs separated by pauses. Input must be in time order. */
export function segment(steps: readonly Step[], gapMs = RUN_GAP_MS): readonly (readonly Step[])[] {
  return steps.reduce<Step[][]>((runs, step) => {
    const current = runs.at(-1);
    const last = current?.at(-1);
    if (!current || !last || step.at - last.at > gapMs) return [...runs, [step]];
    return [...runs.slice(0, -1), [...current, step]];
  }, []);
}

export function describeRun(
  steps: readonly Step[],
  model: WorkflowModel | null,
  nowMs: number,
  gapMs = RUN_GAP_MS,
): RunView {
  const first = steps[0]!;
  const last = steps.at(-1)!;
  const siteIds = collapse(steps.flatMap((s) => (ID_BY_NAME.has(s.site) ? [ID_BY_NAME.get(s.site)!] : [])));
  const recognized = model ? recognize(model, siteIds) : null;
  return {
    id: first.id,
    startedAt: first.at,
    endedAt: last.at,
    live: nowMs - last.at <= gapMs,
    stepCount: steps.length,
    sites: collapse(steps.map((s) => s.site)).slice(-MAX_RUN_SITES),
    workflow: recognized
      ? { id: recognized.workflowId, name: recognized.name, confidence: recognized.confidence }
      : null,
  };
}

/** Most recent run first. */
export function describeRuns(
  steps: readonly Step[],
  model: WorkflowModel | null,
  nowMs: number,
): readonly RunView[] {
  return segment(steps)
    .map((run) => describeRun(run, model, nowMs))
    .reverse()
    .slice(0, MAX_RUNS);
}

/** Suggested name for a workflow being recorded, from what the recognizer sees. */
export function suggestName(steps: readonly Step[], model: WorkflowModel | null): string | null {
  if (steps.length === 0 || !model) return null;
  return describeRun(steps, model, steps.at(-1)!.at).workflow?.name ?? null;
}
