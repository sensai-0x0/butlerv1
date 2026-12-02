import { useEffect, useRef, type KeyboardEvent } from 'react';
import { motion } from 'motion/react';
import { SITE_PRESETS } from '@/core/sites';
import type { Settings, SettingsPatch } from '@/core/settings';
import { TRANSITION } from '@/ui/tokens';
import type { ActiveReflectionView, PresenceView } from '@/contracts/messages';
import { ActiveReflectionAction } from './ActiveReflectionAction';
import { Switch } from './Switch';
import { releaseSites, requestSites } from './permissions';

type Props = Readonly<{
  settings: Settings;
  onPatch: (patch: SettingsPatch) => void;
  onSitesChanged: () => void;
  onClose: () => void;
  activeReflection: ActiveReflectionView;
  workflowSaved: PresenceView['workflowSaved'];
  onOpenActiveReflection: () => void;
}>;

/** Moves focus between rows with the arrow keys, like a command palette. */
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
 * Every setting in one keyboard-first list (⌘K). Butler-wide switches sync with the Mac;
 * site switches ask Chrome for access.
 */
export function ActionsSheet({
  settings,
  onPatch,
  onSitesChanged,
  onClose,
  activeReflection,
  workflowSaved,
  onOpenActiveReflection,
}: Props) {
  const firstRef = useRef<HTMLDivElement>(null);
  useEffect(() => firstRef.current?.querySelector<HTMLButtonElement>('[role="switch"]')?.focus(), []);

  const toggleSite = async (id: string, on: boolean) => {
    const changed = on ? await requestSites([id]) : await releaseSites([id]);
    if (changed) onSitesChanged();
  };

  return (
    <motion.section
      aria-label="Actions"
      initial={{ y: 8, opacity: 0 }}
      animate={{ y: 0, opacity: 1 }}
      transition={TRANSITION.base}
      onKeyDown={(e) => {
        if (e.key === 'Escape') {
          e.stopPropagation();
          onClose();
          return;
        }
        onArrowKeys(e);
      }}
      className="max-h-[400px] space-y-2 overflow-y-auto px-1.5 py-2"
    >
      <div ref={firstRef}>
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
          description="A small bead follows your pointer on watched sites."
          checked={settings.showCursor}
          disabled={!settings.enabled}
          onChange={(v) => onPatch({ showCursor: v })}
        />
      </div>
      <div>
        <h2 className="px-2 pb-0.5 text-[11.5px] text-muted">Watched sites</h2>
        {SITE_PRESETS.map((site) => (
          <Switch
            key={site.id}
            label={site.name}
            description={site.hint}
            checked={settings.siteIds.includes(site.id)}
            onChange={(v) => void toggleSite(site.id, v)}
          />
        ))}
      </div>
      <div>
        <h2 className="px-2 pb-1 text-[11.5px] text-muted">Butler for Mac</h2>
        <ActiveReflectionAction
          activeReflection={activeReflection}
          workflowSaved={workflowSaved}
          onOpen={onOpenActiveReflection}
        />
      </div>
    </motion.section>
  );
}
