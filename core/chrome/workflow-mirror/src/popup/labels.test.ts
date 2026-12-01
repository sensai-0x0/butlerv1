import { describe, expect, it } from 'vitest';
import { contextSummary, placeLabel, stepLabel } from './labels';
import type { Step } from '@/core/presence';

const base: Step = { id: '1', at: 1, kind: 'visit', site: 'GitHub', path: '/:owner/:repo/pull/:id' };

describe('placeLabel', () => {
  it('names well-known app areas in plain words', () => {
    expect(placeLabel('GitHub', '/:owner/:repo/pull/:id')).toBe('GitHub pull request');
    expect(placeLabel('Linear', '/:id/issue/:id')).toBe('Linear issue');
    expect(placeLabel('GitHub', '/:owner/:repo/pull/:id/files')).toBe('GitHub changed files');
  });

  it('falls back to the last readable segment, then the site', () => {
    expect(placeLabel('Notion', '/:id/roadmap')).toBe('Notion roadmap');
    expect(placeLabel('Notion', '/:id')).toBe('Notion');
    expect(placeLabel('Another site', null)).toBe('Another site');
  });

  it('parses a learned place key', () => {
    expect(placeLabel('GitHub /:owner/:repo/pull/:id')).toBe('GitHub pull request');
  });
});

describe('stepLabel', () => {
  it('describes each kind of step', () => {
    expect(stepLabel(base)).toBe('Opened GitHub pull request');
    expect(stepLabel({ ...base, kind: 'click', target: 'button' })).toBe('Clicked a button');
    expect(stepLabel({ ...base, kind: 'switch-tab' })).toBe('Switched to GitHub pull request');
    expect(stepLabel({ ...base, kind: 'switch-window' })).toBe('Changed window to GitHub pull request');
  });
});

describe('contextSummary', () => {
  it('pluralises counts', () => {
    expect(contextSummary({ windows: 1, tabs: 1, watchedTabs: 0, activeSite: null, activeWatched: false })).toBe(
      '1 window, 1 tab',
    );
    expect(contextSummary({ windows: 2, tabs: 9, watchedTabs: 3, activeSite: 'GitHub', activeWatched: true })).toBe(
      '2 windows, 9 tabs, 3 watched',
    );
  });
});
