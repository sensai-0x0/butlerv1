import type { PresenceView } from '@/contracts/messages';
import type { RunView } from '@/core/runs';
import { placeLabel, stepLabel } from '@/core/labels';
import { COPY } from '@/ui/copy.generated';
import { BeadThread } from './BeadThread';
import { Block, NavRow } from './GlassParts';
import type { Screen } from './navigation';
import { relativeTime } from './time';

type Props = Readonly<{
  view: PresenceView;
  onChooseSites: () => void;
  onShowCursor: (on: boolean) => void;
  onGo: (screen: Screen) => void;
  onCandidate: (choice: 'open' | 'dismiss') => void;
}>;

/**
 * Listening: one offer if the Mac sent one, then what Butler knows about this site, the runs it
 * has seen, and the two places to go. Page content and addresses never appear here.
 */
export function Home({ view, onChooseSites, onShowCursor, onGo, onCandidate }: Props) {
  const { runs, settings, patterns, latest, candidate, drafts } = view;
  const now = Date.now();

  return (
    <div className="pb-2">
      <p className="sr-only" aria-live="polite">
        {latest ? stepLabel(latest) : ''}
      </p>
      {candidate && <Offer candidate={candidate} onCandidate={onCandidate} />}
      <SiteStatus view={view} onChooseSites={onChooseSites} onShowCursor={onShowCursor} />

      {runs.length > 0 && <Runs runs={runs} now={now} />}

      {settings.learningEnabled && <Habits patterns={patterns} />}

      <nav aria-label="Places" className="mt-2 border-t border-[var(--g-line)] px-1.5 pt-1.5">
        <NavRow
          label="Sent to your Mac"
          count={drafts.total > 0 ? String(drafts.total) : undefined}
          onClick={() => onGo('sent')}
        />
      </nav>
    </div>
  );
}

function Runs({ runs, now }: { runs: readonly RunView[]; now: number }) {
  const [current, ...earlier] = runs;
  return (
    <div className="px-1.5 pt-2">
      {current && <Section title={current.live ? 'Now' : 'Last seen'} runs={[current]} now={now} />}
      {earlier.length > 0 && <Section title="Earlier" runs={earlier.slice(0, 3)} now={now} />}
    </div>
  );
}

function Section({ title, runs, now }: { title: string; runs: readonly RunView[]; now: number }) {
  return (
    <section aria-label={title} className="pt-1">
      <h2 className="px-2.5 pb-1 text-[11px] font-medium text-muted">{title}</h2>
      <ul>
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
    <li className="flex items-center gap-3 rounded-lg px-2.5 py-1.5 hover:bg-[var(--g-hover)]">
      <span className="w-[56px] shrink-0">
        <BeadThread count={run.sites.length} live={run.live} tone={named ? 'listen' : 'muted'} />
      </span>
      <span className="min-w-0 flex-1">
        <span className={`block truncate text-[13px] ${named ? 'font-medium' : 'text-muted'}`}>
          {run.workflow?.name ?? 'Unnamed run'}
        </span>
        <span className="block truncate text-[11px] text-muted">{run.sites.join(', ')}</span>
      </span>
      <span className="shrink-0 text-[11px] text-muted tabular-nums">
        {run.live ? 'Now' : relativeTime(run.endedAt, now)}
      </span>
    </li>
  );
}

function Offer({
  candidate,
  onCandidate,
}: {
  candidate: NonNullable<PresenceView['candidate']>;
  onCandidate: Props['onCandidate'];
}) {
  return (
    <Block tone="enso">
      <span className="text-[11px] text-muted">{COPY.candidateLabel}</span>
      <h2 className="text-[14px] leading-snug font-semibold">{candidate.targetSummary}</h2>
      <p className="text-[12px] text-muted">{candidate.reason}</p>
      <div className="flex gap-1.5 pt-1.5">
        <button type="button" autoFocus className="g-btn g-btn--primary" onClick={() => onCandidate('open')}>
          {COPY.candidateOpen}
        </button>
        <button type="button" className="g-btn g-btn--ghost" onClick={() => onCandidate('dismiss')}>
          Not now
        </button>
      </div>
      <p className="sr-only">{COPY.candidateEscapeHint}</p>
    </Block>
  );
}

/** Whether Butler watches the active site: none chosen yet, allowed here, or off here. */
function SiteStatus({ view, onChooseSites, onShowCursor }: Pick<Props, 'view' | 'onChooseSites' | 'onShowCursor'>) {
  const { settings, context } = view;
  if (settings.siteIds.length === 0) {
    return (
      <Block tone="quiet">
        <h2 className="text-[13px] font-semibold">Butler isn’t watching any sites yet</h2>
        <p className="text-[11px] leading-snug text-muted">
          Choose where it should listen. Chrome asks you to allow each site, and you can remove them any time.
        </p>
        <div className="pt-1">
          <button type="button" className="g-btn g-btn--primary" onClick={onChooseSites}>
            Choose sites
          </button>
        </div>
      </Block>
    );
  }
  if (!context.activeWatched || !context.activeSite) {
    return (
      <Block tone="quiet">
        <h2 className="text-[13px] font-semibold">Butler is off on this site</h2>
        <p className="text-[11px] leading-snug text-muted">
          It listens only on sites you allow. Add this one in Settings if you repeat work here.
        </p>
      </Block>
    );
  }
  return (
    <Block tone="enso">
      <h2 className="text-[13px] font-semibold">{context.activeSite}</h2>
      <p className="text-[11px] leading-snug text-muted">
        Allowed. Butler notes the steps you take here, never page content or addresses.
      </p>
      <div className="flex items-center gap-3 pt-1 text-[12px]">
        <span className="flex-1" aria-hidden="true">Show Butler on this page</span>
        <button
          type="button"
          role="switch"
          aria-checked={settings.showCursor}
          aria-label="Show Butler on this page"
          onClick={() => onShowCursor(!settings.showCursor)}
          className="rounded-full"
        >
          <span aria-hidden="true" className="g-switch-track block" data-on={settings.showCursor}>
            <span className="g-switch-knob" />
          </span>
        </button>
      </div>
    </Block>
  );
}

function Habits({ patterns }: { patterns: PresenceView['patterns'] }) {
  if (patterns.length === 0) return null;
  return (
    <section aria-label="Habits" className="px-1.5 pt-2">
      <h2 className="px-2.5 pb-1 text-[11px] font-medium text-muted">Habits</h2>
      {patterns.slice(0, 2).map((p) => (
        <p key={`${p.from}${p.to}`} className="flex gap-2 px-2.5 py-1 text-[12px]">
          <span className="min-w-0 flex-1 truncate">
            {placeLabel(p.from)} <span className="text-muted">then</span> {placeLabel(p.to)}
          </span>
          <span className="text-[11px] text-muted tabular-nums">{p.count}×</span>
        </p>
      ))}
    </section>
  );
}
