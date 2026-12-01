import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import {
  BrowserSnapshotSchema,
  SourceSnapshotSchema,
  W3CAnchorSchema,
} from '@/contracts';

const REPO_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../../../../..');

function readSchema(name: string): { required: string[]; properties: Record<string, unknown> } {
  return JSON.parse(
    readFileSync(path.join(REPO_ROOT, 'shared/schemas', `${name}.schema.json`), 'utf8'),
  ) as { required: string[]; properties: Record<string, unknown> };
}

describe('BrowserSnapshotSchema', () => {
  const validSnapshot = {
    tabId: 12,
    windowId: 1,
    origin: 'https://www.notion.so',
    normalizedPath: '/workspace/meeting-notes',
    domVersion: 3,
    generation: 5,
    capturedAtMs: 1_764_633_600_000,
  };

  it('matches BrowserSnapshot.schema.json properties and required keys', () => {
    const schema = readSchema('BrowserSnapshot');
    expect(Object.keys(BrowserSnapshotSchema.shape).sort()).toEqual(Object.keys(schema.properties).sort());
    const required = Object.entries(BrowserSnapshotSchema.shape)
      .filter(([, field]) => !field.isOptional())
      .map(([key]) => key);
    expect(required.sort()).toEqual([...schema.required].sort());
  });

  it('accepts a valid BrowserSnapshot including empty normalizedPath', () => {
    expect(BrowserSnapshotSchema.parse(validSnapshot)).toEqual(validSnapshot);
    expect(BrowserSnapshotSchema.parse({ ...validSnapshot, normalizedPath: '' })).toEqual({
      ...validSnapshot,
      normalizedPath: '',
    });
  });

  it('rejects empty origin, negative integers, floats, missing keys, and extra keys', () => {
    expect(BrowserSnapshotSchema.safeParse({ ...validSnapshot, origin: '' }).success).toBe(false);
    expect(BrowserSnapshotSchema.safeParse({ ...validSnapshot, tabId: -1 }).success).toBe(false);
    expect(BrowserSnapshotSchema.safeParse({ ...validSnapshot, domVersion: 1.5 }).success).toBe(false);
    const { capturedAtMs: _omitted, ...missing } = validSnapshot;
    void _omitted;
    expect(BrowserSnapshotSchema.safeParse(missing).success).toBe(false);
    expect(BrowserSnapshotSchema.safeParse({ ...validSnapshot, extra: true }).success).toBe(false);
  });
});

describe('SourceSnapshotSchema', () => {
  const minimalSource = {
    rootKey: 'chrome',
    contextKey: 'tab:12',
    version: 1,
    generation: 2,
    capturedAtMs: 1_764_633_600_000,
  };

  it('matches SourceSnapshot.schema.json properties and required keys', () => {
    const schema = readSchema('SourceSnapshot');
    expect(Object.keys(SourceSnapshotSchema.shape).sort()).toEqual(Object.keys(schema.properties).sort());
    const required = Object.entries(SourceSnapshotSchema.shape)
      .filter(([, field]) => !field.isOptional())
      .map(([key]) => key);
    expect(required.sort()).toEqual([...schema.required].sort());
  });

  it('accepts minimal required fields and nullable/optional fields', () => {
    expect(SourceSnapshotSchema.parse(minimalSource)).toEqual(minimalSource);
    const full = {
      ...minimalSource,
      documentKey: null,
      sourcePath: null,
      origin: 'https://linear.app',
      normalizedPath: '/team/issue',
      tabId: -1,
      windowId: null,
      domVersion: 0,
      isFocused: true,
    };
    expect(SourceSnapshotSchema.parse(full)).toEqual(full);
  });

  it('rejects isFocused: null (optional-only), negative domVersion, empty rootKey, and extra keys', () => {
    expect(SourceSnapshotSchema.safeParse({ ...minimalSource, isFocused: null }).success).toBe(false);
    expect(SourceSnapshotSchema.safeParse({ ...minimalSource, domVersion: -1 }).success).toBe(false);
    expect(SourceSnapshotSchema.safeParse({ ...minimalSource, rootKey: '' }).success).toBe(false);
    expect(SourceSnapshotSchema.safeParse({ ...minimalSource, extra: 'nope' }).success).toBe(false);
  });
});

describe('W3CAnchorSchema', () => {
  const validAnchor = {
    domVersion: 2,
    exact: 'Q3 customer onboarding',
    prefix: 'Project: ',
    suffix: ' — Owner: Alex',
  };

  it('matches W3CAnchor.schema.json properties and required keys', () => {
    const schema = readSchema('W3CAnchor');
    expect(Object.keys(W3CAnchorSchema.shape).sort()).toEqual(Object.keys(schema.properties).sort());
    const required = Object.entries(W3CAnchorSchema.shape)
      .filter(([, field]) => !field.isOptional())
      .map(([key]) => key);
    expect(required.sort()).toEqual([...schema.required].sort());
  });

  it('accepts valid anchor with empty prefix/suffix and rejects empty exact or negative domVersion', () => {
    expect(W3CAnchorSchema.parse(validAnchor)).toEqual(validAnchor);
    expect(W3CAnchorSchema.parse({ ...validAnchor, prefix: '', suffix: '' })).toEqual({
      ...validAnchor,
      prefix: '',
      suffix: '',
    });
    expect(W3CAnchorSchema.safeParse({ ...validAnchor, exact: '' }).success).toBe(false);
    expect(W3CAnchorSchema.safeParse({ ...validAnchor, domVersion: -1 }).success).toBe(false);
    expect(W3CAnchorSchema.safeParse({ ...validAnchor, extra: 1 }).success).toBe(false);
  });
});
