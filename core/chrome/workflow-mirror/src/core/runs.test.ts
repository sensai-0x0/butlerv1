import { describe, expect, it } from 'vitest';
import type { Step } from './presence';
import { BUNDLED_MODEL } from './workflowModel';
import { RUN_GAP_MS, describeRuns, segment, suggestName } from './runs';

const MIN = 60_000;
let n = 0;
const step = (site: string, at: number, kind: Step['kind'] = 'visit'): Step => ({
  id: `s${++n}`,
  at,
  kind,
  site,
  path: '/:id',
});

describe('segment', () => {
  it('starts a new run after a long pause', () => {
    const steps = [step('Linear', 0), step('GitHub', MIN), step('Notion', MIN + RUN_GAP_MS + 1)];
    expect(segment(steps).map((r) => r.length)).toEqual([2, 1]);
  });

  it('returns nothing for an empty trail', () => {
    expect(segment([])).toEqual([]);
  });
});

describe('describeRuns', () => {
  const bugTriage = [step('Linear', 0), step('Claude', MIN), step('Linear', 2 * MIN)];
  const issueToPr = [
    step('Linear', 60 * MIN),
    step('GitHub', 61 * MIN),
    step('Claude', 62 * MIN),
    step('GitHub', 63 * MIN),
    step('Linear', 64 * MIN),
  ];

  it('tells two different workflows apart, newest first', () => {
    const runs = describeRuns([...bugTriage, ...issueToPr], BUNDLED_MODEL, 65 * MIN);
    expect(runs.map((r) => r.workflow?.name ?? null)).toEqual(['Issue to pull request', 'Bug triage']);
    expect(runs.map((r) => r.live)).toEqual([true, false]);
  });

  it('leaves a run unnamed when the sites do not fit a workflow', () => {
    const runs = describeRuns([step('Another site', 0), step('GitHub', MIN)], BUNDLED_MODEL, 2 * MIN);
    expect(runs[0]?.workflow).toBeNull();
    expect(runs[0]?.sites).toEqual(['Another site', 'GitHub']);
  });

  it('names nothing when the model is unavailable', () => {
    expect(describeRuns(issueToPr, null, 65 * MIN)[0]?.workflow).toBeNull();
  });
});

describe('suggestName', () => {
  it('proposes the recognised workflow for a recording', () => {
    expect(suggestName([step('Linear', 0), step('Claude', 1), step('Linear', 2)], BUNDLED_MODEL)).toBe('Bug triage');
    expect(suggestName([], BUNDLED_MODEL)).toBeNull();
  });
});
