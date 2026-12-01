import { useState, type FormEvent } from 'react';
import { AnimatePresence, motion } from 'motion/react';
import type { Step } from '@/core/presence';
import { stepLabel } from './labels';

const VISIBLE_STEPS = 5;

type Props = Readonly<{
  recording: readonly Step[];
  onSave: (name: string) => void;
  onDiscard: () => void;
}>;

/** The recording in progress, stitched top to bottom, with save and discard. */
export function BuildingPanel({ recording, onSave, onDiscard }: Props) {
  const [name, setName] = useState('');
  const visible = recording.slice(-VISIBLE_STEPS);
  const hidden = recording.length - visible.length;
  const canSave = recording.length > 0 && name.trim().length > 0;

  const submit = (e: FormEvent) => {
    e.preventDefault();
    if (canSave) onSave(name.trim());
  };

  return (
    <div className="space-y-3">
      {recording.length === 0 ? (
        <p className="text-[12px] text-muted">
          Do the task the way you normally would. Clicks and tab changes on watched sites become steps.
        </p>
      ) : (
        <ol aria-label="Recorded steps" className="relative space-y-1 pl-5">
          <span
            aria-hidden="true"
            className="absolute top-2 bottom-2 left-[7px] border-l-[1.5px] border-dashed border-record/60"
          />
          {hidden > 0 && <li className="text-[11.5px] text-muted">{hidden} earlier steps</li>}
          <AnimatePresence initial={false}>
            {visible.map((s) => (
              <motion.li
                key={s.id}
                layout
                initial={{ opacity: 0, x: -6 }}
                animate={{ opacity: 1, x: 0 }}
                className="relative truncate text-[12.5px]"
              >
                <Stitch />
                {stepLabel(s)}
              </motion.li>
            ))}
          </AnimatePresence>
        </ol>
      )}

      <form onSubmit={submit} className="space-y-2">
        <label className="block">
          <span className="sr-only">Workflow name</span>
          <input
            value={name}
            onChange={(e) => setName(e.target.value)}
            maxLength={60}
            placeholder="Name this workflow"
            className="h-8 w-full rounded-lg bg-raised px-2.5 text-[13px] ring-1 ring-line placeholder:text-muted focus:ring-record focus:outline-none"
          />
        </label>
        <div className="flex gap-2">
          <button
            type="submit"
            disabled={!canSave}
            className="h-8 flex-1 rounded-lg bg-record text-[12.5px] font-medium text-on-accent disabled:opacity-40"
          >
            Save workflow
          </button>
          <button
            type="button"
            onClick={onDiscard}
            className="h-8 rounded-lg px-3 text-[12.5px] text-muted ring-1 ring-line hover:bg-raised"
          >
            Discard
          </button>
        </div>
      </form>
    </div>
  );
}

function Stitch() {
  return (
    <svg
      aria-hidden="true"
      width={10}
      height={10}
      viewBox="0 0 10 10"
      className="absolute top-[5px] -left-[17px] rounded-full bg-surface"
    >
      <path d="M2 2 L8 8 M8 2 L2 8" stroke="var(--record)" strokeWidth={1.8} strokeLinecap="round" />
    </svg>
  );
}
