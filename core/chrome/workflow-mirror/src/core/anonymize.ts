import { presetForOrigin } from './sites';

/** Maximum number of path segments kept before truncation. */
const MAX_PATH_DEPTH = 5;
const ID_SEGMENT =
  /^(\d+|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|[0-9a-f]{12,}|[A-Za-z0-9_-]{20,})$/i;
/** Origins whose first two path segments are owner/repo-style identifiers. */
const OWNER_SCOPED_ORIGINS = new Set(['https://github.com']);

export type PathOptions = Readonly<{ collapseOwner?: boolean }>;

/**
 * Reduces a URL path to a structural pattern: ids become `:id`, query and hash are
 * dropped, depth is capped. The result describes *where* in an app, not *which* thing.
 */
export function normalizePath(rawPath: string, options: PathOptions = {}): string {
  const pathOnly = rawPath.split(/[?#]/)[0] ?? '';
  const segments = pathOnly.split('/').filter(Boolean);
  const mapped = segments.map((seg, i) => {
    if (options.collapseOwner && i === 0) return ':owner';
    if (options.collapseOwner && i === 1) return ':repo';
    return ID_SEGMENT.test(seg) ? ':id' : seg.toLowerCase();
  });
  const capped =
    mapped.length > MAX_PATH_DEPTH ? [...mapped.slice(0, MAX_PATH_DEPTH), '…'] : mapped;
  return `/${capped.join('/')}`;
}

export type TargetDescriptor = Readonly<{
  tag: string;
  role: string | null;
  type: string | null;
}>;

const NEVER_DESCRIBE_TYPES = new Set(['password', 'hidden']);
const TAG_ROLES: Readonly<Record<string, string>> = {
  BUTTON: 'button',
  A: 'link',
  SELECT: 'menu',
  TEXTAREA: 'text field',
  SUMMARY: 'disclosure',
};

/** Describes a clicked element by its kind only. Returns null for sensitive controls. */
export function describeTarget(target: TargetDescriptor): string | null {
  const type = target.type?.toLowerCase() ?? null;
  if (type && NEVER_DESCRIBE_TYPES.has(type)) return null;
  if (target.role) return target.role.toLowerCase();
  if (target.tag === 'INPUT') {
    if (type === 'checkbox' || type === 'radio') return type;
    if (type === 'submit' || type === 'button') return 'button';
    return 'text field';
  }
  return TAG_ROLES[target.tag] ?? 'area';
}

export type Place = Readonly<{
  /** Null when the site is not one the user granted; it is never stored. */
  origin: string | null;
  site: string;
  path: string | null;
}>;

/** Turns a tab URL into an anonymised place. Unknown sites collapse to a single bucket. */
export function toPlace(url: string | undefined): Place | null {
  if (!url) return null;
  let parsed: URL;
  try {
    parsed = new URL(url);
  } catch {
    return null;
  }
  if (parsed.protocol !== 'https:' && parsed.protocol !== 'http:') return null;
  const preset = presetForOrigin(parsed.origin);
  if (!preset) return { origin: null, site: 'Another site', path: null };
  return {
    origin: parsed.origin,
    site: preset.name,
    path: normalizePath(parsed.pathname, {
      collapseOwner: OWNER_SCOPED_ORIGINS.has(parsed.origin),
    }),
  };
}
