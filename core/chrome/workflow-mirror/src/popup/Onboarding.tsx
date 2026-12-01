import { useState } from 'react';
import { motion } from 'motion/react';
import { SITE_PRESETS } from '@/core/sites';
import type { SettingsPatch } from '@/core/settings';
import { Switch } from './Switch';
import { requestSites } from './permissions';
import { BrandMark } from './BrandMark';

type Props = Readonly<{
  onPatch: (patch: SettingsPatch) => void;
  onSitesChanged: () => void;
}>;

/** First run: a starter set of sites and two listening choices. Nothing runs until granted. */
export function Onboarding({ onPatch, onSitesChanged }: Props) {
  const [picked, setPicked] = useState<readonly string[]>(
    SITE_PRESETS.filter((s) => s.suggested).map((s) => s.id),
  );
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
    <motion.section
      aria-labelledby="onboarding-title"
      initial={{ opacity: 0, y: 6 }}
      animate={{ opacity: 1, y: 0 }}
      className="space-y-3 p-3"
    >
      <div>
        <h1 id="onboarding-title" className="flex items-center gap-2 text-[15px] leading-tight font-semibold">
          <BrandMark size={22} />
          Where should Butler listen?
        </h1>
        <p className="mt-1 text-[12px] text-muted">
          Butler notices which pages you move between, never what you type. Chrome will ask you to allow each site.
        </p>
      </div>

      <fieldset>
        <legend className="sr-only">Sites</legend>
        <div className="grid grid-cols-2 gap-1.5">
          {SITE_PRESETS.map((site) => {
            const on = picked.includes(site.id);
            return (
              <button
                key={site.id}
                type="button"
                role="checkbox"
                aria-checked={on}
                onClick={() => togglePick(site.id)}
                className="flex h-8 items-center gap-2 rounded-lg px-2 text-left text-[12.5px] ring-1 ring-line transition-colors"
                style={{
                  background: on ? 'var(--raised)' : 'transparent',
                  boxShadow: on ? 'inset 0 0 0 1.5px var(--listen)' : undefined,
                }}
              >
                <span
                  aria-hidden="true"
                  className="block size-2 rounded-full border-[1.5px] border-listen"
                  style={{ background: on ? 'var(--listen)' : 'transparent' }}
                />
                {site.name}
              </button>
            );
          })}
        </div>
      </fieldset>

      <div className="-mx-2">
        <Switch label="Show Butler on pages" checked={showCursor} onChange={setShowCursor} />
        <Switch
          label="Learn my habits"
          description="Off until you choose. Stays on your Mac."
          checked={learning}
          onChange={setLearning}
        />
      </div>

      <div className="flex gap-2">
        <button
          type="button"
          onClick={() => void start()}
          className="h-8 flex-1 rounded-lg bg-ink text-[12.5px] font-medium text-surface"
        >
          Start listening
        </button>
        <button
          type="button"
          onClick={() => onPatch({ onboarded: true })}
          className="h-8 rounded-lg px-3 text-[12.5px] text-muted ring-1 ring-line hover:bg-raised"
        >
          Not now
        </button>
      </div>
    </motion.section>
  );
}
