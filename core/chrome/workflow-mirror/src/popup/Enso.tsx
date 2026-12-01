import { motion } from 'motion/react';

const R = 4;
const CIRCUMFERENCE = 2 * Math.PI * R;
/** Fraction of the ring left open, like the brush lifting off in the logo. */
const GAP = 0.16;

/** A tiny open ring echoing the enso logo. Breathes gently while Butler listens. */
export function Enso({ breathing, size = 10 }: { breathing: boolean; size?: number }) {
  return (
    <motion.svg
      aria-hidden="true"
      width={size}
      height={size}
      viewBox="0 0 10 10"
      className="block"
      animate={breathing ? { scale: [1, 1.2, 1] } : { scale: 1 }}
      transition={breathing ? { duration: 2.4, repeat: Infinity, ease: 'easeInOut' } : { duration: 0 }}
    >
      <circle
        cx={5}
        cy={5}
        r={R}
        fill="none"
        stroke="var(--listen)"
        strokeWidth={1.8}
        strokeLinecap="round"
        strokeDasharray={`${CIRCUMFERENCE * (1 - GAP)} ${CIRCUMFERENCE * GAP}`}
        transform="rotate(115 5 5)"
      />
    </motion.svg>
  );
}
