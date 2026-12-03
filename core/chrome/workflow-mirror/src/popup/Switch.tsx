type Props = Readonly<{
  label: string;
  description?: string;
  checked: boolean;
  disabled?: boolean;
  onChange: (checked: boolean) => void;
}>;

/**
 * A setting with its consequence underneath and the Glass & Enso switch on the right.
 * The whole row is the target, so it clears WCAG 2.5.8 easily.
 */
export function Switch({ label, description, checked, disabled, onChange }: Props) {
  return (
    <button
      type="button"
      role="switch"
      aria-checked={checked}
      disabled={disabled}
      onClick={() => onChange(!checked)}
      className="flex w-full items-center gap-3 rounded-lg px-4 py-2 text-left hover:bg-[var(--g-hover)] disabled:opacity-50"
    >
      <span className="min-w-0 flex-1">
        <span className="block text-[13px] font-medium">{label}</span>
        {description && <span className="block text-[11px] leading-snug text-muted">{description}</span>}
      </span>
      <span aria-hidden="true" className="g-switch-track" data-on={checked}>
        <span className="g-switch-knob" />
      </span>
    </button>
  );
}
