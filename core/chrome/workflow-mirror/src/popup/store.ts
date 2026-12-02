import { create } from 'zustand';
import { browser } from 'wxt/browser';
import { log } from '@/lib/log';
import {
  PRESENCE_PORT,
  PresenceViewSchema,
  type PopupRequest,
  type PresenceView,
} from '@/contracts/messages';

type Port = ReturnType<typeof browser.runtime.connect>;

export type Screen = 'home' | 'actions';

export type PopupState = Readonly<{
  /** Latest validated state from the background. Null until the first message. */
  view: PresenceView | null;
  screen: Screen;
  /** Set when the background sent something the popup could not read. */
  problem: string | null;
  connect: () => () => void;
  send: (request: PopupRequest) => void;
  setScreen: (screen: Screen) => void;
  toggleActions: () => void;
}>;

let port: Port | null = null;

/**
 * Popup UI state. The background owns the truth; this store holds the last validated
 * view of it plus purely local UI state (which screen is showing).
 */
export const usePopupStore = create<PopupState>()((set, get) => ({
  view: null,
  screen: 'home',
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

  setScreen: (screen) => set({ screen }),
  toggleActions: () => set({ screen: get().screen === 'actions' ? 'home' : 'actions' }),
}));
