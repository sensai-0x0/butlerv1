/**
 * Starter set of sites Butler can listen on. Each entry maps to an
 * `optional_host_permissions` pattern; nothing is active until the user grants it.
 */
export type SitePreset = Readonly<{
  id: string;
  name: string;
  /** What Butler would notice there, in the user's terms. */
  hint: string;
  origins: readonly string[];
  /** Pre-selected on the first-run sheet. Still requires an explicit grant. */
  suggested: boolean;
}>;

export const SITE_PRESETS: readonly SitePreset[] = [
  {
    id: 'github',
    name: 'GitHub',
    hint: 'Pull requests, reviews, issues',
    origins: ['https://github.com/*'],
    suggested: true,
  },
  {
    id: 'linear',
    name: 'Linear',
    hint: 'Issues and project updates',
    origins: ['https://linear.app/*'],
    suggested: true,
  },
  {
    id: 'notion',
    name: 'Notion',
    hint: 'Meeting notes and project pages',
    origins: ['https://www.notion.so/*'],
    suggested: false,
  },
  {
    id: 'gdocs',
    name: 'Google Docs',
    hint: 'Drafts and shared documents',
    origins: ['https://docs.google.com/*'],
    suggested: false,
  },
  {
    id: 'chatgpt',
    name: 'ChatGPT',
    hint: 'Prompts you reuse',
    origins: ['https://chatgpt.com/*'],
    suggested: false,
  },
  {
    id: 'claude',
    name: 'Claude',
    hint: 'Prompts you reuse',
    origins: ['https://claude.ai/*'],
    suggested: false,
  },
] as const;

export const ALL_PRESET_ORIGINS: readonly string[] = SITE_PRESETS.flatMap((s) => s.origins);

export function presetById(id: string): SitePreset | undefined {
  return SITE_PRESETS.find((s) => s.id === id);
}

export function originsForSites(ids: readonly string[]): string[] {
  return ids.flatMap((id) => presetById(id)?.origins ?? []);
}

/** Converts `https://github.com/*` into `https://github.com` for origin comparison. */
export function patternToOrigin(pattern: string): string {
  return pattern.replace(/\/\*$/, '');
}

export function presetForOrigin(origin: string): SitePreset | undefined {
  return SITE_PRESETS.find((s) => s.origins.some((p) => patternToOrigin(p) === origin));
}
