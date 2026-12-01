import { animate } from 'motion';
import { COLORS, SPRING, TRANSITION } from '@/ui/tokens';
import type { CursorConfig } from '@/contracts/messages';

/** Offset from the real pointer so Butler never covers what the user is pointing at. */
const OFFSET = 16;
const STITCH_LIFETIME_MS = 9_000;
const MAX_STITCHES = 12;
const SVG_NS = 'http://www.w3.org/2000/svg';
const ENSO_R = 4.5;
const ENSO_CIRCUMFERENCE = 2 * Math.PI * ENSO_R;
/** The open enso while listening; a closed ring while recording. */
const ENSO_OPEN = `${ENSO_CIRCUMFERENCE * 0.84} ${ENSO_CIRCUMFERENCE * 0.16}`;

type Stitch = { readonly x: number; readonly y: number; readonly at: number; readonly node: SVGGElement };

function svg<K extends keyof SVGElementTagNameMap>(tag: K, attrs: Record<string, string | number>) {
  const node = document.createElementNS(SVG_NS, tag);
  Object.entries(attrs).forEach(([k, v]) => node.setAttribute(k, String(v)));
  return node;
}

function styled<K extends keyof HTMLElementTagNameMap>(tag: K, css: Partial<CSSStyleDeclaration>) {
  const node = document.createElement(tag);
  Object.assign(node.style, css);
  return node;
}

/**
 * The on-page presence, drawn without a UI framework so nothing but pointer and click
 * listeners ever touch the host page. Open enso ring while listening; seal-red pill with a
 * step count while building, leaving cross-stitches joined by a dashed thread.
 */
export class CursorView {
  private readonly layer: HTMLDivElement;
  private readonly bead: HTMLDivElement;
  private readonly dot: SVGSVGElement;
  private readonly ring: SVGCircleElement;
  private readonly count: HTMLSpanElement;
  private readonly thread: SVGPathElement;
  private readonly canvas: SVGSVGElement;
  private stitches: readonly Stitch[] = [];
  private config: CursorConfig | null = null;
  private present = false;
  private readonly reduced = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  private readonly sweep: ReturnType<typeof setInterval>;

  constructor(container: HTMLElement) {
    this.layer = styled('div', { position: 'fixed', inset: '0', pointerEvents: 'none', display: 'none' });
    this.layer.setAttribute('aria-hidden', 'true');

    this.canvas = svg('svg', { width: '100%', height: '100%' });
    Object.assign(this.canvas.style, { position: 'fixed', inset: '0', overflow: 'visible' });
    this.thread = svg('path', {
      fill: 'none',
      stroke: COLORS.record,
      'stroke-width': 1.5,
      'stroke-dasharray': '5 4',
      'stroke-linecap': 'round',
      'stroke-opacity': 0.7,
    });
    this.canvas.append(this.thread);

    this.bead = styled('div', {
      position: 'fixed',
      left: '0',
      top: '0',
      display: 'flex',
      alignItems: 'center',
      gap: '4px',
      height: '18px',
      borderRadius: '9px',
      opacity: '0',
      transform: 'translate(-100px, -100px)',
    });
    this.dot = svg('svg', { width: 12, height: 12, viewBox: '0 0 12 12' });
    this.dot.style.display = 'block';
    this.ring = svg('circle', {
      cx: 6,
      cy: 6,
      r: ENSO_R,
      fill: 'none',
      'stroke-width': 2,
      'stroke-linecap': 'round',
      transform: 'rotate(115 6 6)',
    });
    this.dot.append(this.ring);
    this.count = styled('span', {
      font: '600 11px/1 system-ui, sans-serif',
      fontVariantNumeric: 'tabular-nums',
      color: COLORS.paper,
      display: 'none',
    });
    this.bead.append(this.dot, this.count);
    this.layer.append(this.canvas, this.bead);
    container.append(this.layer);

    // Stitches age out so the thread never becomes a permanent page overlay.
    this.sweep = setInterval(() => this.expireStitches(), 1_000);
  }

  update(next: CursorConfig): void {
    const prev = this.config;
    this.config = next;
    this.layer.style.display = next.visible ? 'block' : 'none';
    const building = next.mode === 'building';
    if (prev?.mode !== next.mode) this.applyMode(building);
    if (prev?.mode === 'building' && !building) this.clearStitches();
    if (building && prev?.stepCount !== next.stepCount) this.bumpCount(next.stepCount);
  }

  move(x: number, y: number): void {
    const target = { x: x + OFFSET, y: y + OFFSET };
    if (!this.present) {
      this.present = true;
      this.bead.style.transform = `translate(${target.x}px, ${target.y}px)`;
      animate(this.bead, { opacity: 1, scale: [0.4, 1] }, this.reduced ? { duration: 0 } : TRANSITION.fast);
      return;
    }
    if (this.reduced) {
      this.bead.style.transform = `translate(${target.x}px, ${target.y}px)`;
      return;
    }
    animate(this.bead, target, { type: 'spring', ...SPRING.follow });
  }

  leave(): void {
    if (!this.present) return;
    this.present = false;
    animate(this.bead, { opacity: 0 }, this.reduced ? { duration: 0 } : TRANSITION.fast);
  }

  stitch(x: number, y: number): void {
    const node = svg('g', {});
    node.append(
      svg('circle', { cx: x, cy: y, r: 7, fill: COLORS.paper, 'fill-opacity': 0.85 }),
      svg('path', {
        d: `M${x - 3.5} ${y - 3.5} L${x + 3.5} ${y + 3.5} M${x + 3.5} ${y - 3.5} L${x - 3.5} ${y + 3.5}`,
        stroke: COLORS.record,
        'stroke-width': 2,
        'stroke-linecap': 'round',
      }),
    );
    node.style.transformOrigin = `${x}px ${y}px`;
    this.canvas.append(node);
    if (!this.reduced) animate(node, { scale: [0, 1], opacity: [0, 1] }, { type: 'spring', stiffness: 600, damping: 24 });

    const all = [...this.stitches, { x, y, at: Date.now(), node }];
    const overflow = all.slice(0, Math.max(0, all.length - MAX_STITCHES));
    overflow.forEach((s) => s.node.remove());
    this.stitches = all.slice(overflow.length);
    this.drawThread();
  }

  destroy(): void {
    clearInterval(this.sweep);
    this.layer.remove();
  }

  private applyMode(building: boolean): void {
    this.ring.setAttribute('stroke', building ? COLORS.paper : COLORS.listen);
    this.ring.setAttribute('fill', building ? COLORS.paper : `${COLORS.paper}cc`);
    this.ring.setAttribute('stroke-dasharray', building ? 'none' : ENSO_OPEN);
    this.count.style.display = building ? 'inline' : 'none';
    animate(
      this.bead,
      {
        paddingLeft: building ? '4px' : '0px',
        paddingRight: building ? '6px' : '0px',
        backgroundColor: building ? COLORS.record : `${COLORS.record}00`,
        boxShadow: building ? `0 1px 6px ${COLORS.record}55` : `0 0 0 ${COLORS.record}00`,
      },
      this.reduced ? { duration: 0 } : TRANSITION.base,
    );
    if (!building && !this.reduced) {
      animate(this.dot, { scale: [1, 1.18, 1] }, { duration: 2.4, repeat: Infinity, ease: 'easeInOut' });
    } else {
      animate(this.dot, { scale: 1 }, { duration: 0 });
    }
  }

  private bumpCount(value: number): void {
    this.count.textContent = String(value);
    if (!this.reduced) animate(this.count, { y: [-6, 0], opacity: [0, 1] }, TRANSITION.fast);
  }

  private drawThread(): void {
    const d = this.stitches.map((s, i) => `${i === 0 ? 'M' : 'L'}${s.x} ${s.y}`).join(' ');
    this.thread.setAttribute('d', this.stitches.length > 1 ? d : '');
  }

  private expireStitches(): void {
    const cutoff = Date.now() - STITCH_LIFETIME_MS;
    const expired = this.stitches.filter((s) => s.at < cutoff);
    if (expired.length === 0) return;
    expired.forEach((s) => s.node.remove());
    this.stitches = this.stitches.filter((s) => s.at >= cutoff);
    this.drawThread();
  }

  private clearStitches(): void {
    this.stitches.forEach((s) => s.node.remove());
    this.stitches = [];
    this.drawThread();
  }
}
