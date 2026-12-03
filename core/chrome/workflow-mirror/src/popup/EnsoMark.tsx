import { ENSO_ARC, type EnsoState } from './presence';

const COLOR: Readonly<Record<EnsoState, string>> = {
  listening: 'var(--g-idle)',
  offering: 'var(--accent)',
  recording: 'var(--record)',
  paused: 'var(--warning)',
  offline: 'var(--g-idle)',
};

/**
 * The living presence mark, the same five-state enso as Butler for Mac: open while listening,
 * closed with a dot and one pulse when offering, breathing red while recording, a wide amber
 * gap when paused, and its widest gap when the Mac isn't reachable.
 */
export function EnsoMark({ state, size = 24 }: Readonly<{ state: EnsoState; size?: number }>) {
  const color = COLOR[state];
  const dot = state === 'offering' || state === 'recording';
  return (
    <svg className="g-enso block shrink-0" data-state={state} width={size} height={size} viewBox="0 0 24 24" aria-hidden="true">
      <circle className="pulse" cx={12} cy={12} r={8.5} key={state === 'offering' ? 'pulse' : 'still'} />
      <circle
        className="arc"
        cx={12}
        cy={12}
        r={8.5}
        pathLength={100}
        stroke={color}
        // Disconnected is a broken ring, not a partial one, so it never reads as loading.
        strokeDasharray={state === 'offline' ? '3 5' : `${ENSO_ARC[state]} 100`}
        transform="rotate(-110 12 12)"
      />
      <circle className="dot" cx={12} cy={12} r={2.6} fill={color} style={{ transform: `scale(${dot ? 1 : 0})` }} />
    </svg>
  );
}
