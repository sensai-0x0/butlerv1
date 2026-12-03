/** The popup's views. Home is the root; the others slide in from the right. */
export type Screen = 'home' | 'sent' | 'settings';

export type Direction = 'forward' | 'backward';

const ORDER: readonly Screen[] = ['home', 'sent', 'settings'];

/** Going deeper slides forward; returning toward Home slides back (as on the Mac). */
export function directionTo(from: Screen, to: Screen): Direction {
  return ORDER.indexOf(to) >= ORDER.indexOf(from) ? 'forward' : 'backward';
}

export type Toast = Readonly<{ id: number; text: string }>;

/** How long a confirmation stays on screen. */
export const TOAST_MS = 2800;
