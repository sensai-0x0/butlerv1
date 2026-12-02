import {
  cloneElement,
  forwardRef,
  useEffect,
  useId,
  useRef,
  useState,
  type ButtonHTMLAttributes,
  type HTMLAttributes,
  type ReactElement,
  type ReactNode,
} from 'react';

function classes(...values: Array<string | false | undefined>) {
  return values.filter(Boolean).join(' ');
}

export type ButtonVariant = 'primary' | 'secondary' | 'ghost' | 'danger' | 'record';

type ButtonProps = ButtonHTMLAttributes<HTMLButtonElement> &
  Readonly<{
    variant?: ButtonVariant;
    icon?: ReactNode;
    loading?: boolean;
  }>;

/** Semantic action shared by popup surfaces. Mirrors ButlerButtonStyle on macOS. */
export const Button = forwardRef<HTMLButtonElement, ButtonProps>(function Button(
  { variant = 'secondary', icon, loading = false, disabled, className, children, ...props },
  ref,
) {
  return (
    <button
      {...props}
      ref={ref}
      disabled={disabled || loading}
      aria-busy={loading || undefined}
      className={classes('butler-button', `butler-button--${variant}`, className)}
    >
      {loading ? <span className="butler-spinner" aria-hidden="true" /> : icon}
      <span>{children}</span>
    </button>
  );
});

type TooltipProps = Readonly<{
  label: string;
  align?: 'center' | 'end';
  className?: string;
  children: ReactElement<{ 'aria-describedby'?: string }>;
}>;

/** Delayed on hover, immediate on keyboard focus, hoverable, and dismissible with Escape. */
export function Tooltip({ label, align = 'center', className, children }: TooltipProps) {
  const id = useId();
  const [visible, setVisible] = useState(false);
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);

  const clearTimer = () => {
    if (timer.current) clearTimeout(timer.current);
    timer.current = null;
  };
  const show = (delay = 0) => {
    clearTimer();
    timer.current = setTimeout(() => setVisible(true), delay);
  };
  const hide = () => {
    clearTimer();
    setVisible(false);
  };

  useEffect(() => clearTimer, []);

  return (
    <span
      className={classes('butler-tooltip', className)}
      onMouseEnter={() => show(350)}
      onMouseLeave={hide}
      onFocus={() => show()}
      onBlur={hide}
      onKeyDown={(event) => {
        if (event.key === 'Escape') hide();
      }}
    >
      {cloneElement(children, { 'aria-describedby': id })}
      <span id={id} role="tooltip" className="butler-tooltip__content" data-visible={visible} data-align={align}>
        {label}
      </span>
    </span>
  );
}

type IconButtonProps = ButtonHTMLAttributes<HTMLButtonElement> &
  Readonly<{
    label: string;
    tooltipAlign?: 'center' | 'end';
    children: ReactNode;
  }>;

export const IconButton = forwardRef<HTMLButtonElement, IconButtonProps>(function IconButton(
  { label, tooltipAlign = 'center', className, children, ...props },
  ref,
) {
  return (
    <Tooltip label={label} align={tooltipAlign} className={className}>
      <button {...props} ref={ref} aria-label={label} className="butler-icon-button">
        {children}
      </button>
    </Tooltip>
  );
});

export function Card({ className, ...props }: HTMLAttributes<HTMLDivElement>) {
  return <div {...props} className={classes('butler-card', className)} />;
}

type StatusPillProps = HTMLAttributes<HTMLSpanElement> &
  Readonly<{
    tone?: 'neutral' | 'active' | 'success' | 'warning' | 'danger';
  }>;

export function StatusPill({ tone = 'neutral', className, children, ...props }: StatusPillProps) {
  return (
    <span {...props} className={classes('butler-status', `butler-status--${tone}`, className)}>
      {children}
    </span>
  );
}

export function KeyHint({ children }: { children: ReactNode }) {
  return (
    <kbd className="butler-key-hint" aria-hidden="true">
      {children}
    </kbd>
  );
}
