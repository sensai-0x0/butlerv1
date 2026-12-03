import { useRef, type KeyboardEvent } from 'react';
import type { Mode } from '@/core/presence';

const OPTIONS: readonly { mode: Mode; label: string }[] = [
  { mode: 'listening', label: 'Listening' },
  { mode: 'building', label: 'Building' },
];

type Props = Readonly<{
  mode: Mode;
  stepCount: number;
  disabled: boolean;
  onChange: (mode: Mode) => void;
}>;

/**
 * Listening or Building, as a segmented control whose highlight slides with the pop spring.
 * Red appears only once a recording has a step: colour is a signal, not decoration.
 */
export function ModeDial({ mode, stepCount, disabled, onChange }: Props) {
  const refs = useRef<(HTMLButtonElement | null)[]>([]);
  const at = OPTIONS.findIndex((o) => o.mode === mode);

  const onKeyDown = (e: KeyboardEvent<HTMLDivElement>) => {
    if (!['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown'].includes(e.key)) return;
    e.preventDefault();
    const next = mode === 'listening' ? 'building' : 'listening';
    onChange(next);
    refs.current[OPTIONS.findIndex((o) => o.mode === next)]?.focus();
  };

  return (
    <div
      role="radiogroup"
      aria-label="What Butler is doing"
      aria-disabled={disabled || undefined}
      onKeyDown={onKeyDown}
      className="g-seg"
    >
      <span aria-hidden="true" className="g-seg-thumb" data-at={at} />
      {OPTIONS.map((option, i) => {
        const active = option.mode === mode;
        const recording = active && option.mode === 'building' && stepCount > 0;
        return (
          <button
            key={option.mode}
            ref={(el) => {
              refs.current[i] = el;
            }}
            type="button"
            role="radio"
            aria-checked={active}
            tabIndex={active ? 0 : -1}
            disabled={disabled}
            onClick={() => onChange(option.mode)}
          >
            {option.mode === 'building' && (
              <span
                aria-hidden="true"
                className="block size-1.5 rounded-full"
                style={{ background: recording ? 'var(--record)' : 'var(--g-idle)' }}
              />
            )}
            <span>{option.label}</span>
            {recording && (
              <span className="text-[11px] text-muted tabular-nums" aria-label={`${stepCount} steps`}>
                {stepCount}
              </span>
            )}
          </button>
        );
      })}
    </div>
  );
}
