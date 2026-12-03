import { useState } from 'react';
import { SITE_PRESETS } from '@/core/sites';
import type { SettingsPatch } from '@/core/settings';
import { Block, PopupHeader } from './GlassParts';
import { Switch } from './Switch';
import { requestSites } from './permissions';

type Props = Readonly<{
  onPatch: (patch: SettingsPatch) => void;
  onSitesChanged: () => void;
}>;

/**
 * First run, in the same glass as every other screen: the enso header, one plain question, the
 * sites as a quiet checklist, two choices, and the decision in the footer. Nothing listens until
 * Chrome's own prompt is accepted for each site.
 */
export function Onboarding({ onPatch, onSitesChanged }: Props) {
  const [picked, setPicked] = useState<readonly string[]>(SITE_PRESETS.filter((s) => s.suggested).map((s) => s.id));
  const [showCursor, setShowCursor] = useState(true);
  const [learning, setLearning] = useState(false);

  const togglePick = (id: string) =>
    setPicked((prev) => (prev.includes(id) ? prev.filter((p) => p !== id) : [...prev, id]));

  const start = async () => {
    // Save choices before the permission prompt: Chrome may close the popup while it is open.
    onPatch({ onboarded: true, showCursor, learningEnabled: learning });
    const granted = await requestSites(picked);
    if (granted) onSitesChanged();
  };

  return (
    <section aria-labelledby="onboarding-title" className="flex flex-col">
      <PopupHeader state="listening" status="Set up in this browser" />

      <Block tone="enso">
        <h1 id="onboarding-title" className="text-[14px] leading-snug font-semibold">
          Where should Butler listen?
        </h1>
        <p className="text-[11px] leading-snug text-muted">
          Butler notices which pages you move between, never what you type or what’s on the page. Your browser asks you
          to allow each site.
        </p>
      </Block>

      <fieldset className="px-1.5 pt-2">
        <legend className="sr-only">Sites</legend>
        <p aria-hidden="true" className="px-3 pb-1 text-[11px] font-medium text-muted">
          Sites
        </p>
        {SITE_PRESETS.map((site) => {
          const on = picked.includes(site.id);
          return (
            <button
              key={site.id}
              type="button"
              role="checkbox"
              aria-checked={on}
              onClick={() => togglePick(site.id)}
              className="g-row min-h-[40px]"
            >
              <Check on={on} />
              <span className="min-w-0 flex-1">
                <span className="block text-[13px]">{site.name}</span>
                <span className="block truncate text-[11px] text-muted" aria-hidden="true">
                  {site.hint}
                </span>
              </span>
            </button>
          );
        })}
      </fieldset>

      <div className="mt-1 border-t border-[var(--g-line)] pt-1">
        <Switch label="Show Butler on pages" description="A small bead follows your pointer." checked={showCursor} onChange={setShowCursor} />
        <Switch
          label="Learn my habits"
          description="Off until you choose. Stays on your Mac."
          checked={learning}
          onChange={setLearning}
        />
      </div>

      <footer className="flex items-center gap-1.5 border-t border-[var(--g-line)] py-2 pr-2 pl-3.5">
        <p className="flex-1 text-[11px] text-muted">
          {picked.length === 0 ? 'Pick at least one site' : `${picked.length} site${picked.length === 1 ? '' : 's'}`}
        </p>
        <button type="button" className="g-btn g-btn--ghost" onClick={() => onPatch({ onboarded: true })}>
          Not now
        </button>
        <button
          type="button"
          className="g-btn g-btn--primary"
          disabled={picked.length === 0}
          onClick={() => void start()}
        >
          Start listening
        </button>
      </footer>
    </section>
  );
}

/** An enso-green ring that fills when a site is picked. */
function Check({ on }: Readonly<{ on: boolean }>) {
  return (
    <span
      aria-hidden="true"
      className="flex size-[18px] shrink-0 items-center justify-center rounded-full border-[1.5px] transition-colors"
      style={{ borderColor: on ? 'var(--accent)' : 'var(--g-idle)', background: on ? 'var(--accent)' : 'transparent' }}
    >
      {on && (
        <svg width={10} height={10} viewBox="0 0 10 10">
          <path d="m2 5.2 2 2 4-4.4" fill="none" stroke="var(--on-accent)" strokeWidth={1.8} strokeLinecap="round" strokeLinejoin="round" />
        </svg>
      )}
    </span>
  );
}
