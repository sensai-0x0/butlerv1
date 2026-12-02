const MINUTE = 60_000;
const HOUR = 60 * MINUTE;

/** "Just now", "12 min ago", "3 h ago". Never negative. */
export function relativeTime(thenMs: number, nowMs: number): string {
  const delta = Math.max(0, nowMs - thenMs);
  if (delta < MINUTE) return 'Just now';
  if (delta < HOUR) return `${Math.floor(delta / MINUTE)} min ago`;
  return `${Math.floor(delta / HOUR)} h ago`;
}
