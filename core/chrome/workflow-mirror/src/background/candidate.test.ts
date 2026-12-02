import { describe, expect, it } from 'vitest';
import { decisionPayload, isActive, parseOffer } from './candidate';

const offer = {
  candidateId: 'c1',
  targetSummary: 'Release checklist',
  targetKind: 'note',
  targetRef: 'notes/release.md',
  reason: 'After reviewing this PR, you opened it in 3 of 4 recent sessions.',
  expiresAtMs: 10_000,
  allowedAction: 'open-workflow-console',
};

describe('candidate offers (task-uiux 10.2)', () => {
  it('parses a valid offer from the Mac app', () => {
    expect(parseOffer(offer, 1_000)).toEqual(offer);
  });

  it('rejects expired, malformed or unknown-action offers', () => {
    expect(parseOffer(offer, 10_000)).toBeNull();
    expect(parseOffer({ ...offer, allowedAction: 'run-shell' }, 1_000)).toBeNull();
    expect(parseOffer({ ...offer, extra: true }, 1_000)).toBeNull();
    expect(parseOffer(null, 1_000)).toBeNull();
  });

  it('reports activity by expiry', () => {
    const parsed = parseOffer(offer, 1_000);
    expect(isActive(parsed, 9_999)).toBe(true);
    expect(isActive(parsed, 10_000)).toBe(false);
    expect(isActive(null, 0)).toBe(false);
  });

  it('builds the preview_decision payload with a PreviewChoice value', () => {
    const parsed = parseOffer(offer, 1_000)!;
    expect(decisionPayload(parsed, 'dismiss')).toEqual({ choice: 'dismiss', candidateId: 'c1' });
  });
});
