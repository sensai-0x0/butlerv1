import { AnimatePresence, motion } from 'motion/react';
import type { Pattern, Step } from '@/core/presence';
import { placeLabel, stepLabel } from './labels';

const TRAIL_DOTS = 7;
const WIDTH = 248;

type Props = Readonly<{
  trail: readonly Step[];
  patterns: readonly Pattern[];
  learningEnabled: boolean;
  onOpenSettings: () => void;
  suggestionMessage?: string | null;
  onStartWorkflow?: () => void;
}>;

export function ListeningPanel({
  trail,
  patterns,
  learningEnabled,
  onOpenSettings,
  suggestionMessage,
  onStartWorkflow,
}: Props) {
  const recent = trail.slice(-TRAIL_DOTS);
  const latest = recent.at(-1);

  return (
    <div className="space-y-3">
      <section aria-label="Page suggestion" className="space-y-2">
        <p className="text-[12px] text-muted">{suggestionMessage ?? 'No suggestion for this page'}</p>
        {onStartWorkflow && (
          <button
            type="button"
            onClick={onStartWorkflow}
            className="min-h-8 rounded-lg border border-line bg-raised px-3 text-[12px] font-medium text-ink hover:bg-surface"
          >
            Start workflow
          </button>
        )}
      </section>

      <section aria-label="Where you've been">
        <TrailThread steps={recent} />
        <p className={`mt-1 text-[12px] text-muted ${latest ? 'truncate' : ''}`} aria-live="polite">
          {latest ? stepLabel(latest) : 'Nothing yet. Move between your tabs and Butler will follow.'}
        </p>
        <ol className="sr-only">
          {recent.map((s) => (
            <li key={s.id}>{stepLabel(s)}</li>
          ))}
        </ol>
      </section>

      {learningEnabled ? (
        <Patterns patterns={patterns} />
      ) : (
        <button
          type="button"
          onClick={onOpenSettings}
          className="-mx-2 w-[calc(100%+1rem)] rounded-lg px-2 py-1.5 text-left text-[12px] text-muted hover:bg-raised hover:text-ink"
        >
          Pattern learning is off. Turn it on in settings to see your habits.
        </button>
      )}
    </div>
  );
}

/** Each place you visit becomes a bead on a thread; the newest bead is largest. */
function TrailThread({ steps }: { steps: readonly Step[] }) {
  const gap = WIDTH / (TRAIL_DOTS - 1);
  const offset = WIDTH - (steps.length - 1) * gap;
  return (
    <svg width={WIDTH} height={20} viewBox={`-6 -10 ${WIDTH + 12} 20`} aria-hidden="true" className="block">
      <line x1={0} y1={0} x2={WIDTH} y2={0} stroke="var(--line)" strokeWidth={1.5} strokeDasharray="3 4" />
      <AnimatePresence initial={false}>
        {steps.map((s, i) => {
          const newest = i === steps.length - 1;
          return (
            <motion.circle
              key={s.id}
              cy={0}
              initial={{ cx: WIDTH + gap, r: 0 }}
              animate={{ cx: offset + i * gap, r: newest ? 5 : 3 }}
              exit={{ cx: -gap, r: 0, opacity: 0 }}
              transition={{ type: 'spring', stiffness: 380, damping: 30 }}
              fill={newest ? 'var(--listen)' : 'var(--surface)'}
              stroke="var(--listen)"
              strokeWidth={1.5}
            />
          );
        })}
      </AnimatePresence>
    </svg>
  );
}

function Patterns({ patterns }: { patterns: readonly Pattern[] }) {
  if (patterns.length === 0) {
    return (
      <p className="text-[12px] text-muted">
        No habits yet. Butler needs to see a move at least twice before it counts.
      </p>
    );
  }
  return (
    <section aria-label="Habits Butler has noticed">
      <h2 className="pb-1 text-[11.5px] font-medium text-muted">You often go</h2>
      <ul className="-mx-2 space-y-0.5">
        {patterns.map((p) => (
          <li key={`${p.from}${p.to}`} className="flex items-baseline gap-2 rounded-lg px-2 py-1 hover:bg-raised">
            <span className="min-w-0 flex-1 truncate">
              {placeLabel(p.from)} <span className="text-muted">then</span> {placeLabel(p.to)}
            </span>
            <span className="shrink-0 text-[11.5px] tabular-nums text-muted">{p.count}×</span>
          </li>
        ))}
      </ul>
    </section>
  );
}
