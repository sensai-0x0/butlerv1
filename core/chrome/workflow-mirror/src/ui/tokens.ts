import { TOKENS } from './tokens.generated';

/**
 * Runtime tokens for code that cannot use CSS variables (the on-page cursor) plus motion
 * presets. Values come from shared/design/tokens.json via tokens.generated.ts.
 * Enso green (accent) means listening; seal red (record) means recording.
 */
export const COLORS = {
  ink: TOKENS.color.textPrimary.light,
  paper: TOKENS.color.surface.light,
  sage: '#A9B5AC',
  listen: TOKENS.color.accent.light,
  record: TOKENS.color.record.light,
} as const;

/** Duration-token transitions for every appear, open and change (task-uiux D4 / 7.1). */
export const TRANSITION = {
  fast: { duration: TOKENS.motion.fast, ease: 'easeOut' },
  base: { duration: TOKENS.motion.base, ease: 'easeOut' },
  panel: { duration: TOKENS.motion.panel, ease: 'easeOut' },
} as const;

/** A SwiftUI-style spring (response, damping fraction) as Motion stiffness and damping, mass 1. */
function fromResponse(response: number, dampingFraction: number) {
  const omega = (2 * Math.PI) / response;
  return { type: 'spring', stiffness: omega * omega, damping: 2 * dampingFraction * omega, mass: 1 } as const;
}

/**
 * Springs. `move` (views, width, columns) and `pop` (presses, toasts) are the Mac's two springs
 * from shared/design/tokens.json; `follow` keeps the on-page cursor tracking the pointer.
 */
export const SPRING = {
  move: fromResponse(TOKENS.motion.spring.response, TOKENS.motion.spring.damping),
  pop: fromResponse(TOKENS.motion.pop.response, TOKENS.motion.pop.damping),
  follow: { stiffness: 520, damping: 38, mass: 0.6 },
} as const;
