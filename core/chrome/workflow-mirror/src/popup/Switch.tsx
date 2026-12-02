import { motion } from 'motion/react';
import { TRANSITION } from '@/ui/tokens';

type Props = Readonly<{
  label: string;
  description?: string;
  checked: boolean;
  disabled?: boolean;
  onChange: (checked: boolean) => void;
}>;

/** Labelled on/off row. The whole row is the target, so it clears WCAG 2.5.8 easily. */
export function Switch({ label, description, checked, disabled, onChange }: Props) {
  return (
    <button
      type="button"
      role="switch"
      aria-checked={checked}
      disabled={disabled}
      onClick={() => onChange(!checked)}
      className="flex w-full items-center gap-3 rounded-lg px-2 py-1.5 text-left hover:bg-raised disabled:opacity-50"
    >
      <span className="min-w-0 flex-1">
        <span className="block text-[13px] font-medium">{label}</span>
        {description && <span className="block text-[11.5px] text-muted">{description}</span>}
      </span>
      <span
        aria-hidden="true"
        className="flex h-[18px] w-[30px] shrink-0 items-center rounded-full p-0.5 transition-colors"
        style={{
          background: checked ? 'var(--ink)' : 'var(--line)',
          justifyContent: checked ? 'flex-end' : 'flex-start',
        }}
      >
        <motion.span layout transition={TRANSITION.base} className="block size-[14px] rounded-full bg-surface" />
      </span>
    </button>
  );
}
