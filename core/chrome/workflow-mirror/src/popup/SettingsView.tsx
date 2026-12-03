import { useEffect, useRef, type KeyboardEvent } from 'react';
import { SITE_PRESETS } from '@/core/sites';
import type { Settings, SettingsPatch } from '@/core/settings';
import { Switch } from './Switch';
import { ViewHeader } from './GlassParts';
import { releaseSites, requestSites } from './permissions';

type Props = Readonly<{
  settings: Settings;
  onPatch: (patch: SettingsPatch) => void;
  onSitesChanged: () => void;
  onClose: () => void;
}>;

/** Moves focus between switches with the arrow keys, like a command palette. */
function onArrowKeys(e: KeyboardEvent<HTMLElement>) {
  if (e.key !== 'ArrowDown' && e.key !== 'ArrowUp') return;
  const rows = [...e.currentTarget.querySelectorAll<HTMLButtonElement>('[role="switch"]:not(:disabled)')];
  const index = rows.indexOf(document.activeElement as HTMLButtonElement);
  const next = rows[(index + (e.key === 'ArrowDown' ? 1 : -1) + rows.length) % rows.length];
  if (next) {
    e.preventDefault();
    next.focus();
  }
}

/**
 * Settings (⌘K). Butler-wide switches sync with the Mac, where they also live; allowed sites
 * ask Chrome for access and are the one thing only Chrome can grant.
 */
export function SettingsView({ settings, onPatch, onSitesChanged, onClose }: Props) {
  const listRef = useRef<HTMLDivElement>(null);
  useEffect(() => listRef.current?.querySelector<HTMLButtonElement>('[role="switch"]')?.focus(), []);

  const toggleSite = async (id: string, on: boolean) => {
    const changed = on ? await requestSites([id]) : await releaseSites([id]);
    if (changed) onSitesChanged();
  };

  return (
    <section
      aria-label="Settings"
      onKeyDown={(e) => {
        if (e.key === 'Escape') {
          e.stopPropagation();
          onClose();
          return;
        }
        onArrowKeys(e);
      }}
      className="flex max-h-[460px] flex-col"
    >
      <ViewHeader title="Settings" backTitle="Butler" onBack={onClose} />
      <div ref={listRef} className="overflow-y-auto pb-2">
        <Switch label="Butler is on" checked={settings.enabled} onChange={(v) => onPatch({ enabled: v })} />
        <Switch
          label="Learn my habits"
          description="Stays on your Mac. Turning it off forgets them."
          checked={settings.learningEnabled}
          disabled={!settings.enabled}
          onChange={(v) => onPatch({ learningEnabled: v })}
        />
        <Switch
          label="Show Butler on pages"
          description="A small bead follows your pointer on allowed sites."
          checked={settings.showCursor}
          disabled={!settings.enabled}
          onChange={(v) => onPatch({ showCursor: v })}
        />
        <h3 className="mt-2 border-t border-[var(--g-line)] px-4 pt-3 pb-1 text-[11px] font-medium text-muted">
          Allowed sites
        </h3>
        {SITE_PRESETS.map((site) => (
          <Switch
            key={site.id}
            label={site.name}
            description={site.hint}
            checked={settings.siteIds.includes(site.id)}
            onChange={(v) => void toggleSite(site.id, v)}
          />
        ))}
        <p className="px-4 pt-2 text-[11px] leading-snug text-muted">
          Pausing and learning stay in step with Butler on your Mac.
        </p>
      </div>
    </section>
  );
}
