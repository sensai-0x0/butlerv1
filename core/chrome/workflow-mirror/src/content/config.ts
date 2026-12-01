import type { CursorConfig } from '@/contracts/messages';

export const HIDDEN_CURSOR: CursorConfig = {
  type: 'cursor-config',
  visible: false,
  mode: 'listening',
  stepCount: 0,
};

/**
 * Hand-rolled guard instead of Zod: this runs in every watched page, so the content
 * bundle stays free of the schema library.
 */
export function parseCursorConfig(raw: unknown): CursorConfig | null {
  if (typeof raw !== 'object' || raw === null) return null;
  const r = raw as Record<string, unknown>;
  if (r.type !== 'cursor-config') return null;
  if (typeof r.visible !== 'boolean') return null;
  if (r.mode !== 'listening' && r.mode !== 'building') return null;
  if (typeof r.stepCount !== 'number' || !Number.isInteger(r.stepCount) || r.stepCount < 0) return null;
  return { type: 'cursor-config', visible: r.visible, mode: r.mode, stepCount: r.stepCount };
}
