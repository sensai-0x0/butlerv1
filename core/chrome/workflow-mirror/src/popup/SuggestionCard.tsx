import { useEffect, useRef, type KeyboardEvent } from 'react';
import type { NormalizedCandidateOffer } from '@/contracts/bridge';

type Props = Readonly<{
  candidate: NormalizedCandidateOffer;
  onDecision: (decision: 'open' | 'dismiss' | 'cancel') => void;
}>;

export function SuggestionCard({ candidate, onDecision }: Props) {
  const openRef = useRef<HTMLButtonElement>(null);
  const dismissRef = useRef<HTMLButtonElement>(null);

  useEffect(() => {
    openRef.current?.focus();
  }, [candidate.candidateId]);

  const handleKeyDown = (event: KeyboardEvent<HTMLElement>) => {
    if (event.key === 'Escape') {
      event.preventDefault();
      event.stopPropagation();
      onDecision('cancel');
      return;
    }
    if (event.key === 'ArrowDown') {
      event.preventDefault();
      dismissRef.current?.focus();
      return;
    }
    if (event.key === 'ArrowUp') {
      event.preventDefault();
      openRef.current?.focus();
      return;
    }
    if (event.key === 'Enter') {
      if (document.activeElement === dismissRef.current) {
        event.preventDefault();
        onDecision('dismiss');
      } else if (document.activeElement === openRef.current) {
        event.preventDefault();
        onDecision('open');
      }
    }
  };

  return (
    <section
      aria-label="Workflow suggestion"
      onKeyDown={handleKeyDown}
      className="space-y-2.5 rounded-xl border border-line bg-raised p-3"
    >
      <div className="space-y-1">
        <p className="text-[13px] font-semibold text-ink">{candidate.targetSummary}</p>
        <p className="text-[12px] text-ink">
          <span className="text-muted">Destination: </span>
          <span>{candidate.targetRef}</span>
        </p>
        <p className="text-[11.5px] text-muted">{candidate.reason}</p>
      </div>

      <div className="flex flex-col gap-1.5">
        <button
          ref={openRef}
          type="button"
          onClick={() => onDecision('open')}
          className="min-h-8 w-full rounded-lg bg-ink px-3 text-[12.5px] font-medium text-surface focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ink"
        >
          Open
        </button>
        <button
          ref={dismissRef}
          type="button"
          onClick={() => onDecision('dismiss')}
          className="min-h-8 w-full rounded-lg border border-line bg-surface px-3 text-[12px] text-muted hover:text-ink focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ink"
        >
          Dismiss suggestion
        </button>
      </div>
    </section>
  );
}
