import type { PresenceView } from '@/contracts/messages';
import type { RunView } from '@/core/runs';
import { placeLabel, stepLabel } from '@/core/labels';
import { BeadThread } from './BeadThread';
import { relativeTime } from './time';

type Props = Readonly<{
  view: PresenceView;
  onChooseSites: () => void;
}>;

/** Listening: the runs Butler has seen, each named as a workflow when it recognises one. */
export function Home({ view, onChooseSites }: Props) {
  const { runs, settings, patterns, latest } = view;
  const now = Date.now();

  if (settings.siteIds.length === 0) {
    return (
      <Empty
        text="Butler isn’t watching any sites yet. Choose where it should listen."
        action={{ label: 'Choose sites', onClick: onChooseSites }}
      />
    );
  }
  if (runs.length === 0) {
    return <Empty text="Move between your tabs. Butler names the workflow once it recognises one." />;
  }

  const [current, ...earlier] = runs;
  return (
    <div className="space-y-3">
      <p className="sr-only" aria-live="polite">
        {latest ? stepLabel(latest) : ''}
      </p>
      {current && <Section title={current.live ? 'Now' : 'Last seen'} runs={[current]} now={now} />}
      {earlier.length > 0 && <Section title="Earlier" runs={earlier} now={now} />}
      {settings.learningEnabled && patterns.length > 0 && (
        <section aria-label="Habits">
          <h2 className="px-2 pb-1 text-[11.5px] text-muted">Habits</h2>
          {patterns.slice(0, 2).map((p) => (
            <p key={`${p.from}${p.to}`} className="flex gap-2 px-2 py-1 text-[12.5px]">
              <span className="min-w-0 flex-1 truncate">
                {placeLabel(p.from)} <span className="text-muted">then</span> {placeLabel(p.to)}
              </span>
              <span className="text-[11.5px] text-muted tabular-nums">{p.count}×</span>
            </p>
          ))}
        </section>
      )}
    </div>
  );
}

function Section({ title, runs, now }: { title: string; runs: readonly RunView[]; now: number }) {
  return (
    <section aria-label={title}>
      <h2 className="px-2 pb-1 text-[11.5px] text-muted">{title}</h2>
      <ul className="space-y-0.5">
        {runs.map((run) => (
          <RunRow key={run.id} run={run} now={now} />
        ))}
      </ul>
    </section>
  );
}

function RunRow({ run, now }: { run: RunView; now: number }) {
  const named = run.workflow !== null;
  return (
    <li className="flex items-center gap-3 rounded-[var(--radius-md)] px-2 py-1.5 hover:bg-raised">
      <span className="w-[66px] shrink-0">
        <BeadThread count={run.sites.length} live={run.live} tone={named ? 'listen' : 'muted'} />
      </span>
      <span className="min-w-0 flex-1">
        <span className={`block truncate text-[13px] ${named ? 'font-medium' : 'text-muted'}`}>
          {run.workflow?.name ?? 'Not a workflow yet'}
        </span>
        <span className="block truncate text-[11.5px] text-muted">{run.sites.join(', ')}</span>
      </span>
      <span className="shrink-0 text-[11.5px] text-muted tabular-nums">
        {run.live ? 'Now' : relativeTime(run.endedAt, now)}
      </span>
    </li>
  );
}

function Empty({ text, action }: { text: string; action?: { label: string; onClick: () => void } }) {
  return (
    <div className="space-y-2 px-2 py-3">
      <p className="text-[12.5px] text-muted">{text}</p>
      {action && (
        <button
          type="button"
          onClick={action.onClick}
          className="h-7 rounded-[var(--radius-sm)] bg-ink px-3 text-[12.5px] font-medium text-surface"
        >
          {action.label}
        </button>
      )}
    </div>
  );
}
