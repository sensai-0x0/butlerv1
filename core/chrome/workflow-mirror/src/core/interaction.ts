import { versionKey, type ContextObject } from '@/contracts/context';

/**
 * TypeScript mirror of ButlerCore's InteractionReducer (task-uiux 2.1), so Chrome and
 * macOS share one model. User-facing labels map onto it: Listening covers dormant and
 * aware, Building is a kind of working (origin 'routine').
 */
export type AssistAction = 'explain' | 'improve' | 'extract';
export type OfferStyle = { kind: 'direct'; action: AssistAction } | { kind: 'neutral' };
export type WorkingOrigin = 'chip' | 'hotkey' | 'palette' | 'routine';

export type InteractionState =
  | Readonly<{ kind: 'dormant' }>
  | Readonly<{ kind: 'aware'; context: ContextObject }>
  | Readonly<{ kind: 'offering'; context: ContextObject; style: OfferStyle }>
  | Readonly<{ kind: 'working'; context: ContextObject | null; origin: WorkingOrigin }>;

export type InteractionTrigger =
  | { kind: 'settled-selection' }
  | { kind: 'substantial-draft'; words: number }
  | { kind: 'repeated-routine' }
  | { kind: 'typing' };

export type InteractionEvent =
  | { type: 'context-detected'; context: ContextObject }
  | { type: 'trigger'; trigger: InteractionTrigger; context: ContextObject }
  | { type: 'open-chip' }
  | { type: 'hotkey' }
  | { type: 'open-palette' }
  | { type: 'start-routine' }
  | { type: 'escape' | 'click-outside' | 'context-changed' | 'expired' | 'dismiss' | 'finish' }
  | { type: 'pause' | 'permission-revoked' | 'sensitive-content' | 'app-disabled' };

export const HIGH_CONFIDENCE = 0.85;
export const MEDIUM_CONFIDENCE = 0.6;
export const SUBSTANTIAL_DRAFT_WORDS = 40;
export const DORMANT: InteractionState = { kind: 'dormant' };

export type ConfidenceBand = 'high' | 'medium' | 'low';

export function band(confidence: number): ConfidenceBand {
  if (confidence >= HIGH_CONFIDENCE) return 'high';
  if (confidence >= MEDIUM_CONFIDENCE) return 'medium';
  return 'low';
}

export function suggestedAction(ctx: ContextObject): AssistAction {
  const task = ctx.ui_context.likely_task;
  if (task === 'extract' || task === 'summarize') return 'extract';
  if (task === 'rewrite' || task === 'email_reply') return 'improve';
  return ctx.text_block?.role === 'editable_text' ? 'improve' : 'explain';
}

function contextOf(state: InteractionState): ContextObject | null {
  return state.kind === 'dormant' ? null : state.context;
}

function demote(state: InteractionState): InteractionState {
  const ctx = contextOf(state);
  return ctx ? { kind: 'aware', context: ctx } : DORMANT;
}

function isMeaningful(trigger: InteractionTrigger): boolean {
  if (trigger.kind === 'typing') return false;
  if (trigger.kind === 'substantial-draft') return trigger.words >= SUBSTANTIAL_DRAFT_WORDS;
  return true;
}

function promote(
  state: InteractionState,
  trigger: InteractionTrigger,
  ctx: ContextObject,
  suppressed: ReadonlySet<string>,
): InteractionState {
  if (state.kind === 'working') return state;
  if (ctx.privacy.sensitive) return DORMANT;
  if (!isMeaningful(trigger) || suppressed.has(versionKey(ctx))) return { kind: 'aware', context: ctx };
  switch (band(ctx.confidence)) {
    case 'high':
      return { kind: 'offering', context: ctx, style: { kind: 'direct', action: suggestedAction(ctx) } };
    case 'medium':
      return { kind: 'offering', context: ctx, style: { kind: 'neutral' } };
    case 'low':
      return { kind: 'aware', context: ctx };
  }
}

export function reduceInteraction(
  state: InteractionState,
  event: InteractionEvent,
  suppressed: ReadonlySet<string> = new Set(),
): InteractionState {
  switch (event.type) {
    case 'pause':
    case 'permission-revoked':
    case 'sensitive-content':
    case 'app-disabled':
      return DORMANT;
    case 'context-detected':
      if (state.kind === 'working') return state;
      if (state.kind === 'offering' && versionKey(state.context) === versionKey(event.context)) return state;
      return event.context.privacy.sensitive ? DORMANT : { kind: 'aware', context: event.context };
    case 'trigger':
      return promote(state, event.trigger, event.context, suppressed);
    case 'open-chip':
      return state.kind === 'offering' ? { kind: 'working', context: state.context, origin: 'chip' } : state;
    case 'hotkey':
      if (state.kind === 'working') return demote(state);
      if (state.kind === 'dormant') return { kind: 'working', context: null, origin: 'palette' };
      return { kind: 'working', context: state.context, origin: 'hotkey' };
    case 'open-palette':
      return { kind: 'working', context: contextOf(state), origin: 'palette' };
    case 'start-routine':
      return { kind: 'working', context: contextOf(state), origin: 'routine' };
    case 'context-changed':
      return state.kind === 'working' ? state : demote(state);
    case 'escape':
    case 'click-outside':
    case 'expired':
    case 'dismiss':
    case 'finish':
      return demote(state);
  }
}
