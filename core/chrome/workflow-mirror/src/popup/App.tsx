import { useState, type KeyboardEvent } from 'react';
import { AnimatePresence, motion } from 'motion/react';
import type { PresenceView } from '@/contracts/messages';
import type { SettingsPatch } from '@/core/settings';
import { BrandMark } from './BrandMark';
import { BuildingPanel } from './BuildingPanel';
import { ListeningPanel } from './ListeningPanel';
import { ModeDial } from './ModeDial';
import { Onboarding } from './Onboarding';
import { SettingsSheet } from './SettingsSheet';
import { SuggestionCard } from './SuggestionCard';
import { SyncNote } from './SyncNote';
import { contextSummary } from './labels';
import { usePopupSession, type PopupSessionHandle } from './usePopupSession';
import { usePresence, type PresenceHandle } from './usePresence';

export function App() {
  const presence = usePresence();
  const popupSession = usePopupSession();

  if (!presence.view) return <div className="h-24" aria-busy="true" />;
  if (!presence.view.settings.onboarded) {
    return (
      <Onboarding
        onPatch={(patch) => presence.send({ type: 'patch-settings', patch })}
        onSitesChanged={() => presence.send({ type: 'sites-changed' })}
      />
    );
  }
  return <Main view={presence.view} send={presence.send} popupSession={popupSession} />;
}

function Main({
  view,
  send,
  popupSession,
}: {
  view: PresenceView;
  send: PresenceHandle['send'];
  popupSession: PopupSessionHandle;
}) {
  const [settingsOpen, setSettingsOpen] = useState(false);
  const patch = (p: SettingsPatch) => send({ type: 'patch-settings', patch: p });
  const { settings, context } = view;
  const paused = !settings.enabled;

  if (settingsOpen) {
    return (
      <AnimatePresence initial>
        <SettingsSheet
          key="settings"
          settings={settings}
          bridge={view.bridge}
          bridgeOffline={view.bridgeOffline}
          onPatch={patch}
          onSitesChanged={() => send({ type: 'sites-changed' })}
          onClose={() => setSettingsOpen(false)}
        />
      </AnimatePresence>
    );
  }

  const activeCandidate =
    !paused && view.mode !== 'building' && popupSession.state?.status === 'available'
      ? popupSession.state.candidate
      : null;

  const handleDecision = async (decision: 'open' | 'dismiss' | 'cancel') => {
    await popupSession.decide(decision);
    if (decision === 'cancel') {
      window.close();
    }
  };

  const handleMainKeyDown = (event: KeyboardEvent<HTMLDivElement>) => {
    if (event.key === 'Escape') {
      event.preventDefault();
      void handleDecision('cancel');
    }
  };

  return (
    <div className="flex flex-col" onKeyDown={handleMainKeyDown}>
      <header className="flex items-center gap-2 px-3 pt-3">
        <BrandMark />
        <ModeDial
          mode={view.mode}
          stepCount={view.recording.length}
          disabled={paused}
          onChange={(mode) => send({ type: 'set-mode', mode })}
        />
        <button
          type="button"
          onClick={() => setSettingsOpen(true)}
          aria-label="Settings"
          className="ml-auto grid size-7 place-items-center rounded-lg text-muted hover:bg-raised hover:text-ink"
        >
          <GearIcon />
        </button>
      </header>

      <p className="flex items-baseline justify-between gap-2 px-3 pt-2.5 pb-3 text-[11.5px] text-muted">
        <span className="min-w-0 truncate">
          <span className="text-ink">{context.activeSite ?? 'No tab'}</span>
          {context.activeSite && !context.activeWatched && ' isn’t watched'}
        </span>
        <span className="shrink-0">{contextSummary(context)}</span>
      </p>

      <div className="flex-1 px-3 pb-3">
        <AnimatePresence mode="popLayout" initial={false}>
          <motion.div
            key={paused ? 'paused' : view.mode}
            initial={{ opacity: 0, y: 8 }}
            animate={{ opacity: 1, y: 0 }}
            exit={{ opacity: 0, y: -8 }}
            transition={{ duration: 0.16 }}
          >
            {paused ? (
              <Paused onResume={() => patch({ enabled: true })} />
            ) : view.mode === 'building' ? (
              <BuildingPanel
                recording={view.recording}
                onSave={(name) => send({ type: 'save-recording', name })}
                onDiscard={() => send({ type: 'discard-recording' })}
              />
            ) : activeCandidate ? (
              <SuggestionCard
                candidate={activeCandidate}
                onDecision={(decision) => void handleDecision(decision)}
              />
            ) : (
              <div className="space-y-2">
                {popupSession.lastOpenResult && (
                  <p
                    data-testid="last-open-result"
                    data-butler-initiated={String(Boolean(popupSession.lastOpenResult.butlerInitiated))}
                    className="rounded-lg border border-line bg-raised px-2.5 py-1.5 text-[11.5px] text-ink"
                  >
                    {popupSession.lastOpenResult.status === 'opened'
                      ? `Opened (${popupSession.lastOpenResult.candidateId})`
                      : `Open ${popupSession.lastOpenResult.status}`}
                  </p>
                )}
                <ListeningPanel
                  trail={view.trail}
                  patterns={view.patterns}
                  learningEnabled={settings.learningEnabled}
                  onOpenSettings={() => setSettingsOpen(true)}
                  suggestionMessage={popupSession.state?.message ?? null}
                  onStartWorkflow={() => void popupSession.startWorkflow()}
                />
              </div>
            )}
          </motion.div>
        </AnimatePresence>
      </div>

      <SyncNote bridge={view.bridge} offline={view.bridgeOffline} />
    </div>
  );
}

function Paused({ onResume }: { onResume: () => void }) {
  return (
    <div className="space-y-2">
      <p className="text-[12.5px]">Butler is paused. Nothing is being watched or recorded.</p>
      <button type="button" onClick={onResume} className="h-8 rounded-lg bg-ink px-3 text-[12.5px] font-medium text-surface">
        Resume Butler
      </button>
    </div>
  );
}

function GearIcon() {
  return (
    <svg width="15" height="15" viewBox="0 0 16 16" aria-hidden="true">
      <circle cx="8" cy="8" r="2.2" fill="none" stroke="currentColor" strokeWidth="1.4" />
      <path
        d="M8 1.5v2M8 12.5v2M1.5 8h2M12.5 8h2M3.4 3.4l1.4 1.4M11.2 11.2l1.4 1.4M3.4 12.6l1.4-1.4M11.2 4.8l1.4-1.4"
        stroke="currentColor"
        strokeWidth="1.4"
        strokeLinecap="round"
      />
    </svg>
  );
}
