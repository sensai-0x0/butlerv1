import { useCallback, useEffect, useRef, useState } from 'react';
import { browser } from 'wxt/browser';
import { PRESENCE_PORT, type PopupRequest, type PresenceView } from '@/contracts/messages';

type Port = ReturnType<typeof browser.runtime.connect>;

export type PresenceHandle = Readonly<{
  view: PresenceView | null;
  send: (request: PopupRequest) => void;
}>;

/** Subscribes to background state over a long-lived port for as long as the popup is open. */
export function usePresence(): PresenceHandle {
  const [view, setView] = useState<PresenceView | null>(null);
  const portRef = useRef<Port | null>(null);

  useEffect(() => {
    const port = browser.runtime.connect({ name: PRESENCE_PORT });
    portRef.current = port;
    port.onMessage.addListener((message: unknown) => setView(message as PresenceView));
    return () => {
      portRef.current = null;
      port.disconnect();
    };
  }, []);

  const send = useCallback((request: PopupRequest) => {
    portRef.current?.postMessage(request);
  }, []);

  return { view, send };
}
