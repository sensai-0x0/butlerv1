import { defineContentScript } from 'wxt/utils/define-content-script';
import { createShadowRootUi } from 'wxt/utils/content-script-ui/shadow-root';
import { startPresence } from '@/content/presence';

/**
 * On-page presence. Registered at runtime by the background only for origins the user
 * granted. Lives in a closed shadow root with pointer-events disabled, so it never
 * touches page DOM, intercepts input, or listens to keystrokes. No UI framework runs here.
 */
export default defineContentScript({
  registration: 'runtime',
  async main(ctx) {
    if (window.top !== window) return; // never inside iframes
    const ui = await createShadowRootUi(ctx, {
      name: 'butler-presence',
      position: 'inline',
      anchor: 'html',
      append: 'last',
      mode: 'closed',
      onMount(container, _shadow, host) {
        host.style.setProperty('position', 'fixed', 'important');
        host.style.setProperty('inset', '0', 'important');
        host.style.setProperty('pointer-events', 'none', 'important');
        host.style.setProperty('z-index', '2147483646', 'important');
        return startPresence(ctx, container);
      },
      onRemove(stop) {
        stop?.();
      },
    });
    ui.mount();
  },
});
