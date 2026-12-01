/**
 * Butler's palette, taken from the enso logo (public/logo.png). Shared by the popup
 * (mirrored as CSS variables in style.css) and the on-page cursor, which cannot rely on
 * page CSS. Enso green means listening; seal red means recording.
 */
export const COLORS = {
  ink: '#2F4437',
  paper: '#F7F8F7',
  sage: '#A9B5AC',
  listen: '#4A6656',
  record: '#B5412F',
} as const;

export const SPRING = {
  /** Cursor follow: soft enough to read as a companion, never laggy. */
  follow: { stiffness: 520, damping: 38, mass: 0.6 },
  /** UI state changes inside the popup. */
  ui: { type: 'spring', stiffness: 480, damping: 34 },
} as const;
