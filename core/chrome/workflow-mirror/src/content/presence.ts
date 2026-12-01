import { browser } from 'wxt/browser';
import type { ContentScriptContext } from 'wxt/utils/content-script-context';
import type { ContentMessage } from '@/contracts/messages';
import { HIDDEN_CURSOR, parseCursorConfig } from './config';
import { CursorView } from './cursorView';
import { clickedControl } from './target';

function send(message: ContentMessage): Promise<unknown> {
  return browser.runtime.sendMessage(message).catch(() => undefined);
}

/**
 * Wires the cursor to the page. Only pointer movement (rAF-throttled) and clicks are
 * observed; no keyboard, input, composition, or selection listeners, by design.
 */
export function startPresence(ctx: ContentScriptContext, container: HTMLElement): () => void {
  const view = new CursorView(container);
  let config = HIDDEN_CURSOR;
  view.update(config);

  const accept = (raw: unknown) => {
    const parsed = parseCursorConfig(raw);
    if (!parsed) return;
    config = parsed;
    view.update(parsed);
  };
  void send({ type: 'content-hello' }).then(accept);
  browser.runtime.onMessage.addListener(accept);

  let frame = 0;
  let last = { x: 0, y: 0 };
  ctx.addEventListener(
    window,
    'pointermove',
    (e) => {
      last = { x: e.clientX, y: e.clientY };
      if (frame) return;
      frame = requestAnimationFrame(() => {
        frame = 0;
        if (config.visible) view.move(last.x, last.y);
      });
    },
    { passive: true },
  );
  ctx.addEventListener(document.documentElement, 'pointerleave', () => view.leave(), { passive: true });
  ctx.addEventListener(
    window,
    'click',
    (e) => {
      if (!e.isTrusted || config.mode !== 'building') return;
      const target = clickedControl(e.target);
      if (!target) return;
      void send({ type: 'content-click', target });
      if (config.visible) view.stitch(e.clientX, e.clientY);
    },
    { capture: true, passive: true },
  );

  return () => {
    cancelAnimationFrame(frame);
    browser.runtime.onMessage.removeListener(accept);
    view.destroy();
  };
}
