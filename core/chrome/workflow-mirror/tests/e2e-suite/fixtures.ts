import {
  test as base,
  chromium,
  type BrowserContext,
  type Page,
  type Worker,
} from '@playwright/test';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { ALL_STATIC_ROUTE_MAP } from './fixtures-html';

const HERE = path.dirname(fileURLToPath(import.meta.url));
export const WORKFLOW_MIRROR_ROOT = path.resolve(HERE, '../..');
export const REPO_ROOT = path.resolve(WORKFLOW_MIRROR_ROOT, '../../..');
export const EXTENSION_PATH = path.resolve(WORKFLOW_MIRROR_ROOT, '.output/chrome-mv3');

export type BadgeSnapshot = Readonly<{
  text: string;
  title: string;
}>;

export type E2ESuiteFixtures = {
  context: BrowserContext;
  extensionId: string;
  serviceWorker: Worker;
  installRoutes: (extraRoutes?: Readonly<Record<string, string>>) => Promise<void>;
  openPopup: (viewport?: Readonly<{ width: number; height: number }>) => Promise<Page>;
  openSidePanel: (viewport?: Readonly<{ width: number; height: number }>) => Promise<Page>;
  getBadgeState: () => Promise<BadgeSnapshot>;
};

export function readBuiltManifest(): Record<string, unknown> {
  const manifestPath = path.join(EXTENSION_PATH, 'manifest.json');
  return JSON.parse(fs.readFileSync(manifestPath, 'utf8')) as Record<string, unknown>;
}

/**
 * Playwright fixture suite loading unpacked `.output/chrome-mv3/`.
 * IMPORTANT: Fixture callbacks name their callback parameter `provide` (never `use`)
 * to satisfy `react-hooks/rules-of-hooks` in `eslint.config.js`.
 */
export const test = base.extend<E2ESuiteFixtures>({
  context: async ({ colorScheme, reducedMotion, forcedColors }, provide) => {
    const context = await chromium.launchPersistentContext('', {
      channel: 'chromium',
      headless: true,
      colorScheme: colorScheme ?? 'light',
      reducedMotion: reducedMotion ?? 'no-preference',
      forcedColors: forcedColors ?? 'none',
      args: [
        `--disable-extensions-except=${EXTENSION_PATH}`,
        `--load-extension=${EXTENSION_PATH}`,
      ],
    });
    await provide(context);
    await context.close();
  },

  serviceWorker: async ({ context }, provide) => {
    const worker =
      context.serviceWorkers()[0] ?? (await context.waitForEvent('serviceworker'));
    await provide(worker);
  },

  extensionId: async ({ serviceWorker }, provide) => {
    await provide(new URL(serviceWorker.url()).host);
  },

  installRoutes: async ({ context }, provide) => {
    const install = async (extraRoutes: Readonly<Record<string, string>> = {}): Promise<void> => {
      const merged: Readonly<Record<string, string>> = {
        ...ALL_STATIC_ROUTE_MAP,
        ...extraRoutes,
      };
      await context.route(/^https?:\/\/.+/, async (route) => {
        const reqUrl = route.request().url();
        const body = merged[reqUrl];
        if (body !== undefined) {
          await route.fulfill({
            status: 200,
            contentType: 'text/html; charset=utf-8',
            body,
          });
          return;
        }
        await route.fulfill({
          status: 200,
          contentType: 'text/html; charset=utf-8',
          body: '<!doctype html><html><head><title>Unmatched Fixture</title></head><body><p>Empty route</p></body></html>',
        });
      });
    };
    await provide(install);
  },

  openPopup: async ({ context, extensionId }, provide) => {
    const open = async (
      viewport: Readonly<{ width: number; height: number }> = { width: 288, height: 420 },
    ): Promise<Page> => {
      const page = await context.newPage();
      await page.setViewportSize(viewport);
      await page.goto(`chrome-extension://${extensionId}/popup.html`);
      return page;
    };
    await provide(open);
  },

  openSidePanel: async ({ context, extensionId }, provide) => {
    const open = async (
      viewport: Readonly<{ width: number; height: number }> = { width: 380, height: 760 },
    ): Promise<Page> => {
      const page = await context.newPage();
      await page.setViewportSize(viewport);
      await page.goto(`chrome-extension://${extensionId}/sidepanel.html`);
      return page;
    };
    await provide(open);
  },

  getBadgeState: async ({ serviceWorker }, provide) => {
    const readBadge = async (): Promise<BadgeSnapshot> => {
      return serviceWorker.evaluate(async () => {
        const g = globalThis as unknown as {
          chrome: {
            action: {
              getBadgeText: (details: Record<string, unknown>) => Promise<string>;
              getTitle: (details: Record<string, unknown>) => Promise<string>;
            };
          };
        };
        const [text, title] = await Promise.all([
          g.chrome.action.getBadgeText({}),
          g.chrome.action.getTitle({}),
        ]);
        return { text, title };
      });
    };
    await provide(readBadge);
  },
});

export const expect = test.expect;
