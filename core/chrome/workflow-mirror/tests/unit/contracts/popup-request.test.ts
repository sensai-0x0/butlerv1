import { describe, expect, it } from 'vitest';
import { PopupRequestSchema } from '@/contracts/messages';

describe('PopupRequestSchema save-recording name', () => {
  it.each([
    ['empty', ''],
    ['whitespace only', '   '],
    ['longer than 60 characters', 'a'.repeat(61)],
  ])('rejects a %s name', (_label, name) => {
    expect(PopupRequestSchema.safeParse({ type: 'save-recording', name }).success).toBe(false);
  });

  it('accepts a 60-character name', () => {
    expect(PopupRequestSchema.safeParse({ type: 'save-recording', name: 'a'.repeat(60) }).success).toBe(true);
  });
});
