import { useEffect, useRef } from 'react';
import { motion } from 'motion/react';
import type { CandidateOffer } from '@/background/candidate';
import { COPY } from '@/ui/copy.generated';
import { TRANSITION } from '@/ui/tokens';

type Props = Readonly<{
  candidate: CandidateOffer;
  onOpen: () => void;
  onDismiss: () => void;
}>;

/**
 * A suggestion offered by Butler for Mac, rendered like the macOS context card (task-uiux 10.2):
 * one action, one destination, one reason. Enter opens; Escape closes the popup and keeps the
 * suggestion for later; Dismiss suppresses it.
 */
export function CandidateCard({ candidate, onOpen, onDismiss }: Props) {
  const openRef = useRef<HTMLButtonElement>(null);
  useEffect(() => openRef.current?.focus(), [candidate.candidateId]);

  return (
    <motion.section
      aria-labelledby="candidate-title"
      initial={{ opacity: 0, scale: 0.98 }}
      animate={{ opacity: 1, scale: 1 }}
      transition={TRANSITION.base}
      className="space-y-2 rounded-[10px] bg-raised p-3 ring-1 ring-line"
    >
      <p className="text-[11.5px] text-muted">{COPY.candidateLabel}</p>
      <h2 id="candidate-title" className="text-[13px] leading-snug font-semibold text-ink">
        {candidate.targetSummary}
      </h2>
      <p className="text-[12px] text-muted">{candidate.reason}</p>
      <div className="flex gap-2 pt-1">
        <button
          ref={openRef}
          type="button"
          onClick={onOpen}
          className="h-8 flex-1 rounded-lg bg-listen text-[12.5px] font-medium text-on-accent"
        >
          {COPY.candidateOpen}
        </button>
        <button
          type="button"
          onClick={onDismiss}
          className="h-8 rounded-lg px-3 text-[12.5px] text-muted ring-1 ring-line hover:bg-surface"
        >
          {COPY.candidateDismiss}
        </button>
      </div>
      <p className="sr-only">{COPY.candidateEscapeHint}</p>
    </motion.section>
  );
}
