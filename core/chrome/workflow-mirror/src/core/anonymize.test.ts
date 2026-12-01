import { describe, expect, it } from 'vitest';
import { normalizePath, describeTarget, toPlace } from './anonymize';

describe('normalizePath', () => {
  it('replaces numeric, uuid and hash-like segments with :id', () => {
    expect(normalizePath('/acme/web/pull/1423/files')).toBe('/acme/web/pull/:id/files');
    expect(normalizePath('/doc/3f2b8c1e-9a4d-4c1b-8f00-1234567890ab/edit')).toBe('/doc/:id/edit');
    expect(normalizePath('/c/68a1f0e2b9c84d7f')).toBe('/c/:id');
  });

  it('drops query strings and fragments', () => {
    expect(normalizePath('/issues?q=is%3Aopen#top')).toBe('/issues');
  });

  it('collapses the first two segments on GitHub-like owner/repo paths', () => {
    expect(normalizePath('/acme/web/pull/7', { collapseOwner: true })).toBe('/:owner/:repo/pull/:id');
  });

  it('caps depth so long paths cannot fingerprint a document', () => {
    expect(normalizePath('/a/b/c/d/e/f/g')).toBe('/a/b/c/d/e/…');
  });

  it('returns / for empty input', () => {
    expect(normalizePath('')).toBe('/');
  });
});

describe('describeTarget', () => {
  it('keeps only role and control kind, never text or values', () => {
    expect(describeTarget({ tag: 'BUTTON', role: null, type: null })).toBe('button');
    expect(describeTarget({ tag: 'A', role: null, type: null })).toBe('link');
    expect(describeTarget({ tag: 'INPUT', role: null, type: 'checkbox' })).toBe('checkbox');
    expect(describeTarget({ tag: 'DIV', role: 'tab', type: null })).toBe('tab');
  });

  it('refuses to describe password and hidden fields', () => {
    expect(describeTarget({ tag: 'INPUT', role: null, type: 'password' })).toBeNull();
    expect(describeTarget({ tag: 'INPUT', role: null, type: 'hidden' })).toBeNull();
  });

  it('falls back to "area" for unrecognised elements', () => {
    expect(describeTarget({ tag: 'SECTION', role: null, type: null })).toBe('area');
  });
});

describe('toPlace', () => {
  it('builds a site-labelled place for known origins', () => {
    expect(toPlace('https://github.com/acme/web/pull/9')).toEqual({
      origin: 'https://github.com',
      site: 'GitHub',
      path: '/:owner/:repo/pull/:id',
    });
  });

  it('hides unknown origins behind a generic label', () => {
    expect(toPlace('https://intranet.example.com/hr/payroll')).toEqual({
      origin: null,
      site: 'Another site',
      path: null,
    });
  });

  it('returns null for non-web URLs and garbage', () => {
    expect(toPlace('chrome://settings')).toBeNull();
    expect(toPlace('not a url')).toBeNull();
    expect(toPlace(undefined)).toBeNull();
  });
});
