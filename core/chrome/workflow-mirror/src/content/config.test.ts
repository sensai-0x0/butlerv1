import { describe, expect, it } from 'vitest';
import { parseCursorConfig } from './config';

describe('parseCursorConfig', () => {
  it('accepts a well-formed config', () => {
    const config = { type: 'cursor-config', visible: true, mode: 'building', stepCount: 3 };
    expect(parseCursorConfig(config)).toEqual(config);
  });

  it('rejects anything else', () => {
    expect(parseCursorConfig(null)).toBeNull();
    expect(parseCursorConfig({ type: 'other' })).toBeNull();
    expect(parseCursorConfig({ type: 'cursor-config', visible: true, mode: 'x', stepCount: 1 })).toBeNull();
    expect(parseCursorConfig({ type: 'cursor-config', visible: true, mode: 'listening', stepCount: -1 })).toBeNull();
  });
});
