import { describe, expect, it } from 'vitest';
import {
  INITIAL_PRESENCE,
  MAX_RECORDING,
  MAX_TRAIL,
  reducePresence,
  topPatterns,
  type PresenceState,
  type Step,
} from './presence';

let seq = 0;
function step(partial: Partial<Step> = {}): Step {
  seq += 1;
  return {
    id: `s${seq}`,
    at: seq,
    kind: 'visit',
    site: 'GitHub',
    path: '/:owner/:repo/pull/:id',
    ...partial,
  };
}

const PR = { site: 'GitHub', path: '/:owner/:repo/pull/:id' } as const;
const ISSUE = { site: 'Linear', path: '/:id/issue/:id' } as const;

function visitLoop(state: PresenceState, times: number, learning = true): PresenceState {
  let s = state;
  for (let i = 0; i < times; i += 1) {
    s = reducePresence(s, { type: 'step', step: step(PR), learning });
    s = reducePresence(s, { type: 'step', step: step({ ...ISSUE, kind: 'switch-tab' }), learning });
  }
  return s;
}

describe('reducePresence', () => {
  it('starts listening with nothing recorded', () => {
    expect(INITIAL_PRESENCE.mode).toBe('listening');
    expect(topPatterns(INITIAL_PRESENCE)).toEqual([]);
  });

  it('records clicks only while building', () => {
    const click = step({ kind: 'click', target: 'button' });
    const listening = reducePresence(INITIAL_PRESENCE, { type: 'step', step: click, learning: true });
    expect(listening.recording).toEqual([]);

    const building = reducePresence(INITIAL_PRESENCE, { type: 'set-mode', mode: 'building' });
    const after = reducePresence(building, { type: 'step', step: click, learning: true });
    expect(after.recording).toEqual([click]);
  });

  it('starts a fresh recording each time building begins', () => {
    let s = reducePresence(INITIAL_PRESENCE, { type: 'set-mode', mode: 'building' });
    s = reducePresence(s, { type: 'step', step: step({ kind: 'click' }), learning: false });
    s = reducePresence(s, { type: 'set-mode', mode: 'listening' });
    s = reducePresence(s, { type: 'set-mode', mode: 'building' });
    expect(s.recording).toEqual([]);
  });

  it('bounds the trail and the recording', () => {
    let s = reducePresence(INITIAL_PRESENCE, { type: 'set-mode', mode: 'building' });
    for (let i = 0; i < Math.max(MAX_RECORDING, MAX_TRAIL) + 5; i += 1) {
      s = reducePresence(s, { type: 'step', step: step({ path: `/p${i}` }), learning: false });
    }
    expect(s.recording).toHaveLength(MAX_RECORDING);
    expect(s.trail).toHaveLength(MAX_TRAIL);
  });

  it('ignores repeated visits to the same place', () => {
    let s = reducePresence(INITIAL_PRESENCE, { type: 'step', step: step(PR), learning: true });
    s = reducePresence(s, { type: 'step', step: step(PR), learning: true });
    expect(s.trail).toHaveLength(1);
  });

  it('never learns from Butler-initiated navigation', () => {
    const s = reducePresence(INITIAL_PRESENCE, {
      type: 'step',
      step: step({ butlerInitiated: true }),
      learning: true,
    });
    expect(s).toBe(INITIAL_PRESENCE);
  });

  it('learns transitions only with learning on', () => {
    expect(topPatterns(visitLoop(INITIAL_PRESENCE, 3, false))).toEqual([]);
    const patterns = topPatterns(visitLoop(INITIAL_PRESENCE, 3, true));
    expect(patterns[0]).toMatchObject({
      from: 'GitHub /:owner/:repo/pull/:id',
      to: 'Linear /:id/issue/:id',
      count: 3,
    });
  });

  it('does not learn from unnamed sites', () => {
    let s = reducePresence(INITIAL_PRESENCE, { type: 'step', step: step({ site: 'Another site', path: null }), learning: true });
    s = reducePresence(s, { type: 'step', step: step(PR), learning: true });
    s = reducePresence(s, { type: 'step', step: step({ site: 'Another site', path: null }), learning: true });
    expect(Object.keys(s.transitions)).toHaveLength(0);
  });

  it('forgets everything learned when consent is revoked', () => {
    const learned = visitLoop(INITIAL_PRESENCE, 3);
    const forgotten = reducePresence(learned, { type: 'forget-learning' });
    expect(forgotten.transitions).toEqual({});
    expect(forgotten.trail).toEqual([]);
  });

  it('discarding a recording returns to listening', () => {
    let s = reducePresence(INITIAL_PRESENCE, { type: 'set-mode', mode: 'building' });
    s = reducePresence(s, { type: 'step', step: step({ kind: 'click' }), learning: false });
    s = reducePresence(s, { type: 'discard-recording' });
    expect(s.mode).toBe('listening');
    expect(s.recording).toEqual([]);
  });
});
