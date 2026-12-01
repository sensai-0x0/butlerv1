import logoUrl from '@/assets/butler-logo.png';

type BrandMarkProps = {
  /** Rendered edge length in CSS px. The bitmap is 64px, so it stays sharp up to 3x at 20px. */
  size?: number;
};

/** Butler logo. Decorative: adjacent text or controls carry the accessible name. */
export function BrandMark({ size = 20 }: BrandMarkProps) {
  return (
    <img
      src={logoUrl}
      width={size}
      height={size}
      alt=""
      aria-hidden="true"
      draggable={false}
      className="shrink-0 select-none"
    />
  );
}
