import { useEffect, useRef } from 'react';
import { motion } from 'motion/react';
import { SITE_PRESETS } from '@/core/sites';
import type { Settings, SettingsPatch } from '@/core/settings';
import type { BridgeOfflineReason, BridgeStatus } from '@/contracts/messages';
import { TRANSITION } from '@/ui/tokens';
import { Switch } from './Switch';
import { SyncNote } from './SyncNote';
import { releaseSites, requestSites } from './permissions';

type Props = Readonly<{
  settings: Settings;
  bridge: BridgeStatus;
  bridgeOffline: BridgeOfflineReason | null;
  onPatch: (patch: SettingsPatch) => void;
  onSitesChanged: () => void;
  onClose: () => void;
}>;

/** Replaces the main view; the popup resizes to fit. Three switches and a site list. */
export function SettingsSheet({ settings, bridge, bridgeOffline, onPatch, onSitesChanged, onClose }: Props) {
  const backRef = useRef<HTMLButtonElement>(null);
  useEffect(() => backRef.current?.focus(), []);

  const toggleSite = async (id: string, on: boolean) => {
    const changed = on ? await requestSites([id]) : await releaseSites([id]);
    if (changed) onSitesChanged();
  };

  return (
    <motion.section
      aria-labelledby="settings-title"
      initial={{ x: 24, opacity: 0 }}
      animate={{ x: 0, opacity: 1 }}
      exit={{ x: 24, opacity: 0 }}
      transition={TRANSITION.base}
      onKeyDown={(e) => {
        if (e.key === 'Escape') {
          e.stopPropagation();
          onClose();
        }
      }}
      className="flex flex-col"
    >
      <header className="flex items-center gap-1 px-2 pt-2">
        <button
          ref={backRef}
          type="button"
          onClick={onClose}
          aria-label="Back"
          className="grid size-7 place-items-center rounded-lg hover:bg-raised"
        >
          <svg width="14" height="14" viewBox="0 0 14 14" aria-hidden="true">
            <path d="M9 2 L4 7 L9 12" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" />
          </svg>
        </button>
        <h1 id="settings-title" className="text-[13px] font-semibold">
          Settings
        </h1>
      </header>

      <div className="space-y-3 px-2 pt-2 pb-2">
        <div>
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
          <h2 className="px-2 pb-0.5 text-[11.5px] font-medium text-muted">Watched sites</h2>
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
      </div>

      <SyncNote bridge={bridge} offline={bridgeOffline} paused={!settings.enabled} />
    </motion.section>
  );
}
