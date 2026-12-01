import logoUrl from '@/assets/butler-logo.png';

type BrandMarkProps = {
  /** Rendered edge length in CSS px. The bitmap is 64px, so it stays sharp up to 3x at 20px. */
  size?: number;
};

/**
 * Butler logo. Decorative: adjacent text or controls carry the accessible name.
 * Sits on a paper-coloured plate (dark mode only) so the deep-green enso stays legible
 * against the dark green surface, as it does on the logo's original paper.
 */
export function BrandMark({ size = 20 }: BrandMarkProps) {
  const plate = Math.round(size * 1.2);
  return (
    <span
      aria-hidden="true"
      className="grid shrink-0 place-items-center rounded-full"
      style={{ width: plate, height: plate, background: 'var(--mark-plate)' }}
    >
      <img
        src={logoUrl}
        width={size}
        height={size}
        alt=""
        draggable={false}
        className="select-none"
      />
    </span>
  );
}
