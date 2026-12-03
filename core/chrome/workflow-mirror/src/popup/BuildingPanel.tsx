import { useState, type FormEvent } from 'react';
import type { Step } from '@/core/presence';
import { stepLabel } from '@/core/labels';
import { KeyHint } from '@/ui/primitives';
import { Block } from './GlassParts';

type Props = Readonly<{
  recording: readonly Step[];
  /** What Butler thinks this workflow is; used when the user leaves the name blank. */
  suggestedName: string | null;
  onSave: (name: string) => void;
  onDiscard: () => void;
}>;

/** Recording in the main column: what to do, a name, and Send or Discard. The steps sit beside it. */
export function BuildingPanel({ recording, suggestedName, onSave, onDiscard }: Props) {
  const [name, setName] = useState('');
  const finalName = name.trim() || suggestedName || '';
  const canSave = recording.length > 0 && finalName.length > 0;

  const submit = (e: FormEvent) => {
    e.preventDefault();
    if (canSave) onSave(finalName);
  };

  return (
    <Block tone="record">
      <h2 className="flex items-center gap-2 text-[13px] font-semibold">
        <span aria-hidden="true" className="block size-2 rounded-full bg-[var(--record)]" />
        Recording
      </h2>
      <p className="text-[11px] leading-snug text-muted">
        Do the task the way you normally would. Clicks and tab changes on allowed sites become steps; nothing on the page
        is kept.
      </p>
      <form onSubmit={submit} className="space-y-2 pt-1">
        <label className="block">
          <span className="sr-only">Workflow name</span>
          <input
            value={name}
            onChange={(e) => setName(e.target.value)}
            maxLength={60}
            placeholder={suggestedName ?? 'Name this workflow'}
            className="h-8 w-full rounded-lg bg-[var(--raised)] px-2.5 text-[13px] ring-1 ring-[var(--g-line)] placeholder:text-muted focus:ring-[var(--record)] focus:outline-none"
          />
        </label>
        {suggestedName && !name && (
          <p className="text-[11px] text-muted">Looks like {suggestedName.toLowerCase()}. Press Return to use that name.</p>
        )}
        <div className="flex gap-1.5">
          <button type="submit" disabled={!canSave} className="g-btn g-btn--record">
            Save workflow
            <KeyHint>↵</KeyHint>
          </button>
          <button type="button" onClick={onDiscard} className="g-btn g-btn--ghost">
            Discard
          </button>
        </div>
      </form>
    </Block>
  );
}

/** The steps so far, each rising in as it is captured. Butler keeps the steps, never the page. */
export function RecordingColumn({ recording }: Readonly<{ recording: readonly Step[] }>) {
  return (
    <aside
      aria-label="Recorded steps"
      className="flex h-full w-[260px] shrink-0 flex-col gap-2 border-l border-[var(--g-line)] bg-[var(--g-record-tint)] px-4 py-3.5"
    >
      <h2 className="text-[13px] font-semibold">Steps</h2>
      {recording.length === 0 ? (
        <p className="text-[11px] leading-snug text-muted">Steps appear here as you go.</p>
      ) : (
        <ol aria-live="polite" className="space-y-1.5 overflow-y-auto">
          {recording.map((step, index) => (
            <li key={step.id} className="g-step flex items-start gap-2 text-[12px]">
              <span className="flex size-4 shrink-0 items-center justify-center rounded-full bg-[var(--record)] text-[10px] text-[var(--on-accent)] tabular-nums">
                {index + 1}
              </span>
              <span className="min-w-0 flex-1 leading-snug">{stepLabel(step)}</span>
            </li>
          ))}
        </ol>
      )}
    </aside>
  );
}
