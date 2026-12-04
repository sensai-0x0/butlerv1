import { useEffect, useRef, type KeyboardEvent as ReactKeyboardEvent, type ReactNode } from 'react';
import { AnimatePresence, motion, useReducedMotion } from 'motion/react';
import type { PresenceView } from '@/contracts/messages';
import type { SettingsPatch } from '@/core/settings';
import { COPY } from '@/ui/copy.generated';
import { SPRING } from '@/ui/tokens';
import { BuildingPanel, RecordingColumn } from './BuildingPanel';
import { Footer } from './Footer';
import { Block, PopupHeader, ToastLayer } from './GlassParts';
import { Home } from './Home';
import { ModeDial } from './ModeDial';
import type { Direction } from './navigation';
import { Onboarding } from './Onboarding';
import { ensoPresence, popupWidth } from './presence';
import { SentView } from './SentView';
import { SettingsView } from './SettingsView';
import { usePopupStore } from './store';

export function App() {
  const view = usePopupStore((s) => s.view);
  const problem = usePopupStore((s) => s.problem);
  const connect = usePopupStore((s) => s.connect);
  const send = usePopupStore((s) => s.send);

  useEffect(() => connect(), [connect]);

  if (problem) return <p className="p-4 text-[12px]" role="alert">{problem}</p>;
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

/** Going deeper slides in from the right and the old view drifts left; back is the mirror. */
const SLIDE = {
  enter: (direction: Direction) => ({ x: direction === 'forward' ? '100%' : -80, opacity: direction === 'forward' ? 1 : 0 }),
  center: { x: 0, opacity: 1 },
  exit: (direction: Direction) => ({ x: direction === 'forward' ? -80 : '100%', opacity: direction === 'forward' ? 0 : 1 }),
};

const FADE = { enter: { opacity: 0 }, center: { opacity: 1 }, exit: { opacity: 0 } };

function Shell({ view }: { view: PresenceView }) {
  const screen = usePopupStore((s) => s.screen);
  const direction = usePopupStore((s) => s.direction);
  const toast = usePopupStore((s) => s.toast);
  const send = usePopupStore((s) => s.send);
  const setScreen = usePopupStore((s) => s.setScreen);
  const toggleSettings = usePopupStore((s) => s.toggleSettings);
  const reduceMotion = useReducedMotion();
  const patch = (p: SettingsPatch) => send({ type: 'patch-settings', patch: p });
  const paused = !view.settings.enabled;
  const building = !paused && view.mode === 'building';
  const presence = ensoPresence(view);
  // The steps column shows only on Home, so the popup only widens there.
  const width = popupWidth(screen === 'home' ? view : { ...view, mode: 'listening' });

  // Room grows with the work: the body width drives the popup window's width.
  useEffect(() => document.body.style.setProperty('--popup-width', `${width}px`), [width]);

  const rootRef = useRef<HTMLDivElement>(null);
  // Focus Butler's own root so ⌘K works at once. Scoped to the popup, never to a page.
  useEffect(() => rootRef.current?.focus(), []);
  const onShortcut = (e: ReactKeyboardEvent<HTMLDivElement>) => {
    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'k') {
      e.preventDefault();
      toggleSettings();
    }
  };

  const views: Record<typeof screen, ReactNode> = {
    home: <HomeScreen view={view} />,
    sent: (
      <SentView
        view={view}
        onBack={() => setScreen('home')}
        onOpenActiveReflection={() => send({ type: 'open-active-reflection' })}
      />
    ),
    settings: (
      <SettingsView
        settings={view.settings}
        onPatch={patch}
        onSitesChanged={() => send({ type: 'sites-changed' })}
        onClose={() => setScreen('home')}
      />
    ),
  };

  return (
    <div ref={rootRef} tabIndex={-1} onKeyDown={onShortcut} className="relative flex flex-col outline-none">
      <PopupHeader state={presence.state} status={presence.status} />

      <div className="flex min-h-[240px]">
        <main className="relative w-[340px] shrink-0 overflow-hidden">
          <AnimatePresence initial={false} mode="popLayout" custom={direction}>
            <motion.div
              key={screen}
              custom={direction}
              variants={reduceMotion ? FADE : SLIDE}
              initial="enter"
              animate="center"
              exit="exit"
              transition={reduceMotion ? { duration: 0.12 } : SPRING.move}
            >
              {views[screen]}
            </motion.div>
          </AnimatePresence>
        </main>
        <AnimatePresence initial={false}>
          {building && screen === 'home' && (
            <motion.div
              key="steps"
              initial={{ width: 0, opacity: 0 }}
              animate={{ width: 260, opacity: 1 }}
              exit={{ width: 0, opacity: 0 }}
              transition={reduceMotion ? { duration: 0.12 } : SPRING.move}
              className="overflow-hidden"
            >
              <RecordingColumn recording={view.recording} />
            </motion.div>
          )}
        </AnimatePresence>
      </div>

      <Footer
        bridge={view.bridge}
        offline={view.bridgeOffline}
        paused={paused}
        unsyncedDrafts={view.drafts.unsynced}
        actionsOpen={screen === 'settings'}
        onToggleActions={toggleSettings}
      />
      <ToastLayer toast={toast} />
    </div>
  );
}

/** Home: the mode dial over whichever body fits — paused, building, or listening. */
function HomeScreen({ view }: { view: PresenceView }) {
  const send = usePopupStore((s) => s.send);
  const setScreen = usePopupStore((s) => s.setScreen);
  const showToast = usePopupStore((s) => s.showToast);
  const patch = (p: SettingsPatch) => send({ type: 'patch-settings', patch: p });
  const paused = !view.settings.enabled;
  const building = !paused && view.mode === 'building';

  return (
    <>
      <div className="px-3.5 pt-3">
        <ModeDial
          mode={view.mode}
          stepCount={view.recording.length}
          disabled={paused}
          onChange={(mode) => send({ type: 'set-mode', mode })}
        />
      </div>
      {paused ? (
        <Block tone="quiet">
          <p className="text-[12px]">{COPY.pausedMessage}</p>
          <div className="pt-1">
            <button type="button" className="g-btn g-btn--primary" onClick={() => patch({ enabled: true })}>
              {COPY.pausedResume}
            </button>
          </div>
        </Block>
      ) : building ? (
        <BuildingPanel
          recording={view.recording}
          suggestedName={view.suggestedName}
          onSave={(name) => {
            send({ type: 'save-recording', name });
            showToast('Sent to your Mac for review');
          }}
          onDiscard={() => {
            send({ type: 'discard-recording' });
            showToast('Discarded the recording');
          }}
        />
      ) : (
        <Home
          view={view}
          onChooseSites={() => setScreen('settings')}
          onShowCursor={(on) => patch({ showCursor: on })}
          onGo={setScreen}
          onCandidate={(choice) => send({ type: 'candidate-decision', choice })}
        />
      )}
    </>
  );
}
