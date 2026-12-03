import type { ReactNode } from 'react';
import { AnimatePresence, motion } from 'motion/react';
import { EnsoMark } from './EnsoMark';
import type { Toast } from './navigation';
import type { EnsoState } from './presence';

/** Every popup screen opens the same way: the enso, "Butler", and what it is doing. */
export function PopupHeader({ state, status }: Readonly<{ state: EnsoState; status: string }>) {
  return (
    <header className="flex h-[52px] shrink-0 items-center gap-2.5 border-b border-[var(--g-line)] px-3.5">
      <EnsoMark state={state} />
      <div className="min-w-0 flex-1">
        <p className="text-[13px] font-semibold">Butler</p>
        <p className="truncate text-[11px] text-muted" aria-live="polite">
          {status}
        </p>
      </div>
    </header>
  );
}

/** A deeper view's header: back to where you came from, and this view's title. */
export function ViewHeader({ title, backTitle, onBack }: Readonly<{ title: string; backTitle: string; onBack: () => void }>) {
  return (
    <div className="flex h-11 shrink-0 items-center gap-1 pr-2.5 pl-1.5">
      <button
        type="button"
        onClick={onBack}
        aria-label={`Back to ${backTitle}`}
        className="flex h-7 items-center gap-0.5 rounded-[7px] pr-2 pl-1 text-[12px] text-[var(--accent)] hover:bg-[var(--g-hover)]"
      >
        <Chevron direction="left" />
        {backTitle}
      </button>
      <h2 className="text-[13px] font-semibold">{title}</h2>
    </div>
  );
}

/** A place to go: label, a quiet count, a chevron. */
export function NavRow({ label, count, onClick }: Readonly<{ label: string; count?: string; onClick: () => void }>) {
  return (
    <button type="button" className="g-row" onClick={onClick}>
      <span className="flex-1">{label}</span>
      {count && <span className="text-[11px] text-muted tabular-nums">{count}</span>}
      <Chevron direction="right" />
    </button>
  );
}

export function Chevron({ direction }: Readonly<{ direction: 'left' | 'right' }>) {
  return (
    <svg width={12} height={12} viewBox="0 0 16 16" aria-hidden="true" className="shrink-0 opacity-70">
      <path
        d={direction === 'left' ? 'm10 3-5 5 5 5' : 'm6 3 5 5-5 5'}
        fill="none"
        stroke="currentColor"
        strokeWidth={1.8}
        strokeLinecap="round"
        strokeLinejoin="round"
      />
    </svg>
  );
}

/** A tinted block about one thing: this site, a recording, an offer. */
export function Block({ tone, children }: Readonly<{ tone: 'enso' | 'record' | 'quiet'; children: ReactNode }>) {
  return <div className={`g-block g-block--${tone}`}>{children}</div>;
}

/** Confirms what just happened, then leaves on its own. Announced to screen readers. */
export function ToastLayer({ toast }: Readonly<{ toast: Toast | null }>) {
  return (
    <div className="pointer-events-none absolute inset-x-0 bottom-12 flex justify-center" aria-live="polite">
      <AnimatePresence>
        {toast && (
          <motion.p
            key={toast.id}
            initial={{ opacity: 0, y: 16 }}
            animate={{ opacity: 1, y: 0 }}
            exit={{ opacity: 0, y: 16 }}
            transition={{ type: 'spring', bounce: 0.3, duration: 0.45 }}
            className="rounded-[10px] bg-[var(--ink)] px-3.5 py-2 text-[12px] whitespace-nowrap text-[var(--surface)] shadow-lg"
          >
            {toast.text}
          </motion.p>
        )}
      </AnimatePresence>
    </div>
  );
}
