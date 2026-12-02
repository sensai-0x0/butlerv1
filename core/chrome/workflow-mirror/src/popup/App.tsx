import { useEffect, useRef, type KeyboardEvent as ReactKeyboardEvent } from 'react';
import { AnimatePresence, motion } from 'motion/react';
import type { PresenceView } from '@/contracts/messages';
import type { SettingsPatch } from '@/core/settings';
import { COPY } from '@/ui/copy.generated';
import { TRANSITION } from '@/ui/tokens';
import { ActionsSheet } from './ActionsSheet';
import { Button } from '@/ui/primitives';
import { BrandMark } from './BrandMark';
import { BuildingPanel } from './BuildingPanel';
import { CandidateCard } from './CandidateCard';
import { Footer } from './Footer';
import { Home } from './Home';
import { ModeDial } from './ModeDial';
import { Onboarding } from './Onboarding';
import { usePopupStore } from './store';

export function App() {
  const view = usePopupStore((s) => s.view);
  const problem = usePopupStore((s) => s.problem);
  const connect = usePopupStore((s) => s.connect);
  const send = usePopupStore((s) => s.send);

  useEffect(() => connect(), [connect]);

  if (problem) return <p className="p-4 text-[12.5px]" role="alert">{problem}</p>;
  if (!view) return <div className="h-24" aria-busy="true" />;
  if (!view.settings.onboarded) {
    return (
      <Onboarding
        onPatch={(patch) => send({ type: 'patch-settings', patch })}
        onSitesChanged={() => send({ type: 'sites-changed' })}
      />
    );
  }
  return <Shell view={view} />;
}

function Shell({ view }: { view: PresenceView }) {
  const screen = usePopupStore((s) => s.screen);
  const send = usePopupStore((s) => s.send);
  const setScreen = usePopupStore((s) => s.setScreen);
  const toggleActions = usePopupStore((s) => s.toggleActions);
  const patch = (p: SettingsPatch) => send({ type: 'patch-settings', patch: p });
  const paused = !view.settings.enabled;

  const rootRef = useRef<HTMLDivElement>(null);
  // Focus Butler's own root so ⌘K works at once. Scoped to the popup, never to a page.
  useEffect(() => rootRef.current?.focus(), []);
  const onShortcut = (e: ReactKeyboardEvent<HTMLDivElement>) => {
    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'k') {
      e.preventDefault();
      toggleActions();
    }
  };

  return (
    <div ref={rootRef} tabIndex={-1} onKeyDown={onShortcut} className="flex flex-col outline-none">
      <header className="flex items-center gap-2 border-b border-line px-3 py-2.5">
        <BrandMark />
        <ModeDial
          mode={view.mode}
          stepCount={view.recording.length}
          disabled={paused}
          onChange={(mode) => send({ type: 'set-mode', mode })}
        />
      </header>

      <main className="min-h-[148px]">
        {screen === 'actions' ? (
          <ActionsSheet
            settings={view.settings}
            onPatch={patch}
            onSitesChanged={() => send({ type: 'sites-changed' })}
            onClose={() => setScreen('home')}
            activeReflection={view.activeReflection}
            workflowSaved={view.workflowSaved}
            onOpenActiveReflection={() => send({ type: 'open-active-reflection' })}
          />
        ) : (
          <AnimatePresence mode="popLayout" initial={false}>
            <motion.div
              key={paused ? 'paused' : view.mode}
              initial={{ opacity: 0, y: 6 }}
              animate={{ opacity: 1, y: 0 }}
              exit={{ opacity: 0, y: -6 }}
              transition={TRANSITION.fast}
              className="space-y-2 px-1.5 py-2"
            >
              {paused ? (
                <Paused onResume={() => patch({ enabled: true })} />
              ) : view.mode === 'building' ? (
                <BuildingPanel
                  recording={view.recording}
                  suggestedName={view.suggestedName}
                  onSave={(name) => send({ type: 'save-recording', name })}
                  onDiscard={() => send({ type: 'discard-recording' })}
                />
              ) : (
                <>
                  {view.candidate && (
                    <CandidateCard
                      candidate={view.candidate}
                      onOpen={() => send({ type: 'candidate-decision', choice: 'open' })}
                      onDismiss={() => send({ type: 'candidate-decision', choice: 'dismiss' })}
                    />
                  )}
                  <Home view={view} onChooseSites={() => setScreen('actions')} />
                </>
              )}
            </motion.div>
          </AnimatePresence>
        )}
      </main>

      <Footer
        bridge={view.bridge}
        offline={view.bridgeOffline}
        paused={paused}
        unsyncedDrafts={view.drafts.unsynced}
        actionsOpen={screen === 'actions'}
        onToggleActions={toggleActions}
      />
    </div>
  );
}

function Paused({ onResume }: { onResume: () => void }) {
  return (
    <div className="space-y-2 px-2 py-3">
      <p className="text-[12.5px]">{COPY.pausedMessage}</p>
      <Button type="button" onClick={onResume} variant="primary">
        {COPY.pausedResume}
      </Button>
    </div>
  );
}
