import { TOKENS } from './tokens.generated';

/**
 * Butler's palette for code that cannot use CSS variables (the on-page cursor lives in
 * a closed shadow root on someone else's page). Values come from shared/design/tokens.json.
 * Listen green means Butler is following along; record red means it is building.
 */
export const COLORS = {
  ink: TOKENS.color.light.ink,
  paper: TOKENS.color.light.surface,
  listen: TOKENS.color.light.listen,
  record: TOKENS.color.light.record,
} as const;

export const SPRING = {
  /** Cursor follow: soft enough to read as a companion, never laggy. */
  follow: { stiffness: 520, damping: 38, mass: 0.6 },
  /** UI state changes inside the popup and the Mac panel. */
  ui: { type: 'spring', stiffness: TOKENS.motion.stiffness, damping: TOKENS.motion.damping },
} as const;
