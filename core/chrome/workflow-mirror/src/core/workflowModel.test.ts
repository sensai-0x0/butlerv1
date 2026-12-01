import { describe, expect, it } from 'vitest';
import fixture from '@/models/workflow-recognizer.fixture.json';
import { BUNDLED_MODEL, featurize, recognize, score, sentenceCase } from './workflowModel';

describe('workflow model', () => {
  it('loads and validates the bundled model', () => {
    expect(BUNDLED_MODEL).not.toBeNull();
  });

  it('matches the Python trainer on every held-out parity case', () => {
    const model = BUNDLED_MODEL!;
    expect(fixture.length).toBeGreaterThan(10);
    for (const c of fixture) {
      const s = score(model, c.sites);
      expect(s.classId).toBe(c.expectedClass);
      expect(s.confidence).toBeCloseTo(c.expectedConfidence, 4);
    }
  });

  it('counts unigrams and bigrams like the trainer', () => {
    expect(Object.fromEntries(featurize(['linear', 'github', 'linear']))).toEqual({
      'u:linear': 2,
      'u:github': 1,
      'b:linear>github': 1,
      'b:github>linear': 1,
    });
  });

  it('names a clear issue-to-PR run and stays quiet on a single site', () => {
    const model = BUNDLED_MODEL!;
    expect(recognize(model, ['linear', 'github', 'claude', 'github', 'linear'])?.name).toBe('Issue to pull request');
    expect(recognize(model, ['github'])).toBeNull();
    expect(recognize(model, ['github', 'github'])).toBeNull();
  });

  it('writes names in sentence case', () => {
    expect(sentenceCase('Research and Decision Record')).toBe('Research and decision record');
  });
});
