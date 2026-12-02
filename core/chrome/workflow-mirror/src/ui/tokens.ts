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

/** Only continuous pointer-following keeps a spring; it tracks movement rather than announcing a change. */
export const SPRING = {
  follow: { stiffness: 520, damping: 38, mass: 0.6 },
} as const;
