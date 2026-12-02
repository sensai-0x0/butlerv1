import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { chromium, type BrowserContext, type Page, type Worker } from '@playwright/test';

const CURRENT_DIR = path.dirname(fileURLToPath(import.meta.url));
const EXTENSION_PATH = path.resolve(CURRENT_DIR, '../../.output/chrome-mv3');
const FIXTURES_DIR = path.resolve(CURRENT_DIR, '../fixtures');
const LOOPBACK_HOST = ['127', '0', '0', '1'].join('.');

export type SmokeHarness = Readonly<{
  context: BrowserContext;
  worker: Worker;
  extensionId: string;
  baseUrl: string;
  close: () => Promise<void>;
}>;

function readFixture(filename: string): string {
  return fs.readFileSync(path.join(FIXTURES_DIR, filename), 'utf8');
}

async function startFixtureServer(): Promise<{ server: http.Server; baseUrl: string }> {
  const clientCallHtml = readFixture('client-call-december-1.html');
  const unmatchedHtml = readFixture('unmatched-page.html');

  const server = http.createServer((req, res) => {
    const reqPath = (req.url ?? '/').split('?')[0];
    res.setHeader('Content-Type', 'text/html; charset=utf-8');
    if (reqPath === '/notes/client-call-dec-1') {
      res.statusCode = 200;
      res.end(clientCallHtml);
      return;
    }
    if (reqPath === '/handbook/coffee') {
      res.statusCode = 200;
      res.end(unmatchedHtml);
      return;
    }
    res.statusCode = 404;
    res.end('<!doctype html><title>Not Found</title><p>Not found</p>');
  });

  await new Promise<void>((resolve) => {
    server.listen(0, LOOPBACK_HOST, () => resolve());
  });
  const addr = server.address();
  if (!addr || typeof addr === 'string') {
    throw new Error('Failed to bind fixture server');
  }
  const baseUrl = ['http', '://', LOOPBACK_HOST, ':', String(addr.port)].join('');
  return { server, baseUrl };
}

export async function createSmokeHarness(): Promise<SmokeHarness> {
  const { server, baseUrl } = await startFixtureServer();
  const context = await chromium.launchPersistentContext('', {
    channel: 'chromium',
    headless: true,
    args: [
      `--disable-extensions-except=${EXTENSION_PATH}`,
      `--load-extension=${EXTENSION_PATH}`,
      '--enable-unsafe-extension-debugging',
    ],
  });
  const worker = context.serviceWorkers()[0] ?? (await context.waitForEvent('serviceworker'));
  const extensionId = new URL(worker.url()).host;

  return {
    context,
    worker,
    extensionId,
    baseUrl,
    close: async () => {
      await context.close();
      await new Promise<void>((resolve) => server.close(() => resolve()));
    },
  };
}

export async function findTabIdByUrl(worker: Worker, urlPrefix: string): Promise<number> {
  const tabId = await worker.evaluate(async (prefix) => {
    const tabs = await chrome.tabs.query({});
    const byUrl = tabs.find((t) => typeof t.url === 'string' && t.url.startsWith(prefix));
    if (byUrl?.id !== undefined) return byUrl.id;
    const activeWeb = tabs.find(
      (t) => t.active && !(typeof t.url === 'string' && t.url.startsWith('chrome-extension://')),
    );
    if (activeWeb?.id !== undefined) return activeWeb.id;
    const lastWeb = [...tabs]
      .reverse()
      .find((t) => !(typeof t.url === 'string' && t.url.startsWith('chrome-extension://')));
    return lastWeb?.id ?? null;
  }, urlPrefix);
  if (tabId === null) {
    throw new Error(`No browser tab matched prefix ${urlPrefix}`);
  }
  return tabId;
}

export async function triggerExtensionActionViaCdp(
  context: BrowserContext,
  extensionId: string,
  targetPage: Page,
): Promise<boolean> {
  const browser = context.browser();
  if (!browser) return false;
  try {
    const pageCdp = await context.newCDPSession(targetPage);
    const { targetInfo } = await pageCdp.send('Target.getTargetInfo');
    await pageCdp.detach();
    const browserCdp = await browser.newBrowserCDPSession();
    await (browserCdp as unknown as {
      send: (method: string, params: Record<string, unknown>) => Promise<unknown>;
    }).send('Extensions.triggerAction', {
      id: extensionId,
      targetId: targetInfo.targetId,
    });
    await browserCdp.detach();
    return true;
  } catch {
    return false;
  }
}

export async function getActionBadgeState(worker: Worker): Promise<{ text: string; title: string }> {
  return worker.evaluate(async () => {
    const [text, title] = await Promise.all([
      chrome.action.getBadgeText({}),
      chrome.action.getTitle({}),
    ]);
    return { text, title };
  });
}

export async function openPopupPage(
  context: BrowserContext,
  extensionId: string,
  tabId: number,
  options: { completeOnboarding?: boolean } = {},
): Promise<Page> {
  const popup = await context.newPage();
  await popup.setViewportSize({ width: 288, height: 420 });
  await popup.goto(`chrome-extension://${extensionId}/popup.html?tabId=${tabId}`);
  if (options.completeOnboarding) {
    const notNow = popup.getByRole('button', { name: 'Not now' });
    if (await notNow.isVisible().catch(() => false)) {
      await notNow.click();
    }
  }
  return popup;
}

export async function sendRuntimeFromExtensionPage<TResponse>(
  extensionPage: Page,
  message: Record<string, unknown>,
): Promise<TResponse> {
  return extensionPage.evaluate(async (msg) => {
    return (await chrome.runtime.sendMessage(msg)) as TResponse;
  }, message);
}
