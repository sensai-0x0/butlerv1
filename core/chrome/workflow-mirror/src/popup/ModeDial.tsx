import { useRef, type KeyboardEvent } from 'react';
import { motion } from 'motion/react';
import type { Mode } from '@/core/presence';
import { TRANSITION } from '@/ui/tokens';
import { Enso } from './Enso';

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
 * Two-position dial. The thumb slides between states and changes from an enso-green ring
 * (listening) to a seal-red pill carrying the step count (building).
 */
export function ModeDial({ mode, stepCount, disabled, onChange }: Props) {
  const refs = useRef<(HTMLButtonElement | null)[]>([]);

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
      className="relative grid grid-cols-2 rounded-full bg-raised p-0.5 ring-1 ring-line"
    >
      {OPTIONS.map((option, i) => {
        const active = option.mode === mode;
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
            className="relative z-10 flex h-7 min-w-[88px] items-center justify-center gap-1.5 rounded-full px-3 text-[12px] font-medium transition-colors disabled:cursor-not-allowed disabled:opacity-50"
            style={{ color: active && option.mode === 'building' ? 'var(--on-accent)' : undefined }}
          >
            {active && (
              <motion.span
                layoutId="mode-thumb"
                transition={TRANSITION.base}
                className="absolute inset-0 -z-10 rounded-full"
                style={{
                  background: option.mode === 'building' ? 'var(--record)' : 'var(--surface)',
                  boxShadow: option.mode === 'listening' ? 'inset 0 0 0 1.5px var(--listen)' : 'none',
                }}
              />
            )}
            <Glyph mode={option.mode} active={active} />
            <span>{option.label}</span>
            {active && option.mode === 'building' && stepCount > 0 && (
              <motion.span
                key={stepCount}
                initial={{ y: -4, opacity: 0 }}
                animate={{ y: 0, opacity: 1 }}
                className="tabular-nums"
                aria-label={`${stepCount} steps`}
              >
                {stepCount}
              </motion.span>
            )}
          </button>
        );
      })}
    </div>
  );
}

function Glyph({ mode, active }: { mode: Mode; active: boolean }) {
  if (mode === 'listening') return <Enso breathing={active} />;
  return (
    <span
      aria-hidden="true"
      className="block size-2 rounded-full"
      style={{ background: active ? 'var(--on-accent)' : 'var(--record)' }}
    />
  );
}
