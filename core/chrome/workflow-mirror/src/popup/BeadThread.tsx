import { motion } from 'motion/react';

const GAP = 11;
const R = 3;
const R_LAST = 4.5;

type Props = Readonly<{
  /** One bead per place, oldest first. */
  count: number;
  /** Live runs fill their newest bead; past runs are drawn hollow. */
  live: boolean;
  tone?: 'listen' | 'muted';
  max?: number;
}>;

/**
 * Butler's signature: a workflow drawn as beads on a thread, one per site visited.
 * The same glyph is drawn natively in the Mac app (BeadThread.swift).
 */
export function BeadThread({ count, live, tone = 'listen', max = 6 }: Props) {
  const shown = Math.max(1, Math.min(count, max));
  const width = (shown - 1) * GAP + R_LAST * 2 + 2;
  const color = tone === 'listen' ? 'var(--listen)' : 'var(--muted)';
  return (
    <svg width={width} height={12} viewBox={`0 -6 ${width} 12`} aria-hidden="true" className="block shrink-0">
      <line x1={R_LAST} x2={width - R_LAST} y1={0} y2={0} stroke="var(--line)" strokeWidth={1.5} />
      {Array.from({ length: shown }, (_, i) => {
        const last = i === shown - 1;
        return (
          <motion.circle
            key={i}
            cx={R_LAST + 1 + i * GAP}
            cy={0}
            initial={false}
            animate={{ r: last ? R_LAST : R }}
            fill={last && live ? color : 'var(--surface)'}
            stroke={color}
            strokeWidth={1.5}
          />
        );
      })}
    </svg>
  );
}
