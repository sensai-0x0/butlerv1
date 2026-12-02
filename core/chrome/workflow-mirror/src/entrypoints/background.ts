import { browser } from 'wxt/browser';
import { defineBackground } from 'wxt/utils/define-background';
import { PRESENCE_PORT } from '@/contracts/messages';
import { ChromeRuntimeMessageSchema } from '@/contracts/runtime-messages';
import { Controller } from '@/background/controller';
import { log } from '@/lib/log';

export default defineBackground({
  type: 'module',
  main() {
    const controller = new Controller();
    const ready = controller.start().catch((error: unknown) => log.error('startup failed', error));

    browser.runtime.onInstalled.addListener(() => {
      void ready.then(() => controller.registerContextMenus());
    });

    browser.contextMenus.onClicked.addListener((info, tab) => {
      void ready.then(() => controller.handleContextMenuClick(info, tab));
    });

    browser.runtime.onConnect.addListener((port) => {
      if (port.name !== PRESENCE_PORT || port.sender?.id !== browser.runtime.id) return;
      void ready.then(() => {
        const detach = controller.attachView((view) => port.postMessage(view));
        port.onMessage.addListener((message: unknown) => controller.handlePopupRequest(message));
        port.onDisconnect.addListener(detach);
      });
    });

    browser.runtime.onMessage.addListener((message: unknown, sender, sendResponse) => {
      if (sender.id !== browser.runtime.id) return false;
      const runtimeMsg = ChromeRuntimeMessageSchema.safeParse(message);
      if (runtimeMsg.success) {
        void ready
          .then(() => controller.handleRuntimeMessage(runtimeMsg.data, sender))
          .then(sendResponse);
        return true;
      }
      void ready.then(() => sendResponse(controller.handleContentMessage(message, sender.tab?.url)));
      return true;
    });

    browser.permissions.onAdded.addListener(() => void ready.then(() => controller.handlePermissionsChanged()));
    browser.permissions.onRemoved.addListener(() => void ready.then(() => controller.handlePermissionsChanged()));
  },
});
