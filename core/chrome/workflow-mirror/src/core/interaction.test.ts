import { describe, expect, it } from 'vitest';
import { ContextObjectSchema, versionKey, type ContextObject } from '@/contracts/context';
import { DORMANT, band, reduceInteraction, suggestedAction, type InteractionState } from './interaction';

function ctx(partial: Partial<ContextObject> = {}, confidence = 0.9): ContextObject {
  return ContextObjectSchema.parse({
    app: 'Chrome',
    surface: 'web_content',
    text_block: { id: 'body', role: 'editable_text', content_scope: 'selection', text: 'Hello there', selection: [0, 11] },
    ui_context: { visible_elements: [] },
    confidence,
    privacy: { redacted_fields: [], retention: 'session_only' },
    ...partial,
  });
}

describe('ContextObjectSchema', () => {
  it('rejects unknown keys and out-of-range confidence', () => {
    expect(ContextObjectSchema.safeParse({ ...ctx(), extra: 1 }).success).toBe(false);
    expect(ContextObjectSchema.safeParse({ ...ctx(), confidence: 1.2 }).success).toBe(false);
  });

  it('gives the same version key for the same context', () => {
    expect(versionKey(ctx())).toBe(versionKey(ctx()));
    expect(versionKey(ctx())).not.toBe(versionKey(ctx({ app: 'Other' })));
  });
});

describe('reduceInteraction (mirror of ButlerCore)', () => {
  const settled = { kind: 'settled-selection' } as const;

  it('detects context, then promotes by confidence band', () => {
    expect(reduceInteraction(DORMANT, { type: 'context-detected', context: ctx() }).kind).toBe('aware');
    for (const [confidence, expected] of [
      [0.59, 'aware'],
      [0.6, 'offering'],
      [0.84, 'offering'],
      [0.85, 'offering'],
    ] as const) {
      const c = ctx({}, confidence);
      const next = reduceInteraction({ kind: 'aware', context: c }, { type: 'trigger', trigger: settled, context: c });
      expect(next.kind).toBe(expected);
    }
  });

  it('never promotes on typing or short drafts', () => {
    const c = ctx({}, 1);
    const aware: InteractionState = { kind: 'aware', context: c };
    expect(reduceInteraction(aware, { type: 'trigger', trigger: { kind: 'typing' }, context: c })).toEqual(aware);
    expect(
      reduceInteraction(aware, { type: 'trigger', trigger: { kind: 'substantial-draft', words: 39 }, context: c }),
    ).toEqual(aware);
  });

  it('honours dismissal suppression', () => {
    const c = ctx();
    const next = reduceInteraction(
      { kind: 'aware', context: c },
      { type: 'trigger', trigger: settled, context: c },
      new Set([versionKey(c)]),
    );
    expect(next.kind).toBe('aware');
  });

  it('goes dormant on pause, revocation and sensitive content', () => {
    const offering: InteractionState = { kind: 'offering', context: ctx(), style: { kind: 'neutral' } };
    for (const type of ['pause', 'permission-revoked', 'sensitive-content', 'app-disabled'] as const) {
      expect(reduceInteraction(offering, { type })).toEqual(DORMANT);
    }
    const sensitive = ctx({ privacy: { redacted_fields: [], retention: 'session_only', sensitive: true } });
    expect(reduceInteraction(DORMANT, { type: 'context-detected', context: sensitive })).toEqual(DORMANT);
  });

  it('keeps working sessions sticky and closes them on escape', () => {
    const c = ctx();
    const working = reduceInteraction({ kind: 'offering', context: c, style: { kind: 'neutral' } }, { type: 'open-chip' });
    expect(working).toEqual({ kind: 'working', context: c, origin: 'chip' });
    expect(reduceInteraction(working, { type: 'context-changed' })).toBe(working);
    expect(reduceInteraction(working, { type: 'escape' })).toEqual({ kind: 'aware', context: c });
  });

  it('opens the palette from dormant and starts routines as working', () => {
    expect(reduceInteraction(DORMANT, { type: 'hotkey' })).toEqual({ kind: 'working', context: null, origin: 'palette' });
    expect(reduceInteraction(DORMANT, { type: 'start-routine' })).toEqual({ kind: 'working', context: null, origin: 'routine' });
  });

  it('matches Swift band and suggested-action rules', () => {
    expect(band(0.85)).toBe('high');
    expect(band(0.6)).toBe('medium');
    expect(band(0.59)).toBe('low');
    expect(suggestedAction(ctx({ ui_context: { visible_elements: [], likely_task: 'summarize' } }))).toBe('extract');
    expect(suggestedAction(ctx())).toBe('improve');
  });
});
