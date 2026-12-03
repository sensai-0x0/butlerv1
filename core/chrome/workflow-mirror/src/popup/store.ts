import { create } from 'zustand';
import { browser } from 'wxt/browser';
import { log } from '@/lib/log';
import {
  PRESENCE_PORT,
  PresenceViewSchema,
  type PopupRequest,
  type PresenceView,
} from '@/contracts/messages';
import { directionTo, TOAST_MS, type Direction, type Screen, type Toast } from './navigation';

type Port = ReturnType<typeof browser.runtime.connect>;

export type { Screen } from './navigation';

export type PopupState = Readonly<{
  /** Latest validated state from the background. Null until the first message. */
  view: PresenceView | null;
  screen: Screen;
  /** Which way the last view change slid, so the outgoing view leaves the right way. */
  direction: Direction;
  /** A short confirmation of what just happened. */
  toast: Toast | null;
  /** Set when the background sent something the popup could not read. */
  problem: string | null;
  connect: () => () => void;
  send: (request: PopupRequest) => void;
  setScreen: (screen: Screen) => void;
  /** ⌘K: open Settings, or return Home from it. */
  toggleSettings: () => void;
  showToast: (text: string) => void;
}>;

let port: Port | null = null;

/**
 * Popup UI state. The background owns the truth; this store holds the last validated
 * view of it plus purely local UI state (which screen is showing).
 */
export const usePopupStore = create<PopupState>()((set, get) => ({
  view: null,
  screen: 'home',
  direction: 'forward',
  toast: null,
  problem: null,

  connect: () => {
    const current = browser.runtime.connect({ name: PRESENCE_PORT });
    port = current;
    current.onMessage.addListener((message: unknown) => {
      const parsed = PresenceViewSchema.safeParse(message);
      if (parsed.success) {
        set({ view: parsed.data, problem: null });
      } else {
        log.error('popup received an unreadable view', parsed.error.issues);
        set({ problem: 'Butler could not read its own state. Close and reopen this popup.' });
      }
    });
    return () => {
      if (port === current) port = null;
      current.disconnect();
    };
  },

  send: (request) => {
    if (!port) {
      log.warn(`popup dropped ${request.type}: not connected`);
      return;
    }
    port.postMessage(request);
  },

  setScreen: (screen) => set({ screen, direction: directionTo(get().screen, screen) }),
  toggleSettings: () => {
    const next = get().screen === 'settings' ? 'home' : 'settings';
    set({ screen: next, direction: directionTo(get().screen, next) });
  },
  showToast: (text) => {
    const toast = { id: (get().toast?.id ?? 0) + 1, text };
    set({ toast });
    setTimeout(() => {
      if (get().toast?.id === toast.id) set({ toast: null });
    }, TOAST_MS);
  },
}));
