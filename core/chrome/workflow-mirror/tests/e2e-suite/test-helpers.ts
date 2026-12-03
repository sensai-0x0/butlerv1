import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import type { BrowserContext, Page, Worker } from '@playwright/test';
import type { ChromeRuntimeMessage } from '../../src/contracts/runtime-messages';

export function resolveBunBinary(): string {
  const candidates = [
    process.env.BUN_BIN,
    path.join(process.env.HOME ?? '', 'Library/Application Support/reflex/bun/bin/bun'),
    'bun',
  ].filter((c): c is string => Boolean(c));

  for (const candidate of candidates) {
    if (candidate === 'bun') {
      try {
        const resolved = execFileSync('which', ['bun'], { encoding: 'utf8' }).trim();
        if (resolved) return resolved;
      } catch {
        continue;
      }
    } else if (fs.existsSync(candidate)) {
      return candidate;
    }
  }
  return 'bun';
}

export type CliResult = Readonly<{
  status: number;
  stdout: string;
  stderr: string;
}>;

export function runCli(
  command: string,
  args: readonly string[],
  cwd: string,
  stdinData?: string,
): CliResult {
  try {
    const stdout = execFileSync(command, [...args], {
      cwd,
      encoding: 'utf8',
      input: stdinData,
      stdio: ['pipe', 'pipe', 'pipe'],
    });
    return { status: 0, stdout, stderr: '' };
  } catch (err: unknown) {
    const e = err as { status?: number; stdout?: string; stderr?: string };
    return {
      status: typeof e.status === 'number' ? e.status : 1,
      stdout: e.stdout ?? '',
      stderr: e.stderr ?? '',
    };
  }
}

export async function openFixturePage(context: BrowserContext, url: string): Promise<Page> {
  const page = await context.newPage();
  await page.goto(url, { waitUntil: 'domcontentloaded' });
  await page.bringToFront();
  return page;
}

export async function sendRuntimeMessage<T = unknown>(
  extensionPage: Page,
  message: ChromeRuntimeMessage,
): Promise<T> {
  const payload: unknown = message;
  const raw = await extensionPage.evaluate(async (msg: unknown) => {
    const g = globalThis as unknown as {
      chrome: {
        runtime: {
          sendMessage: (m: unknown) => Promise<unknown>;
        };
      };
    };
    return g.chrome.runtime.sendMessage(msg);
  }, payload);
  return raw as T;
}

export async function getActiveTabId(extensionPage: Page, urlPrefix?: string): Promise<number> {
  return extensionPage.evaluate(async (prefix) => {
    const g = globalThis as unknown as {
      chrome: {
        tabs: {
          query: (q: Record<string, unknown>) => Promise<Array<{ id?: number; url?: string; active?: boolean }>>;
        };
      };
    };
    const tabs = await g.chrome.tabs.query({});
    const byUrl = prefix
      ? tabs.find((t) => typeof t.url === 'string' && t.url.startsWith(prefix))
      : undefined;
    if (byUrl && byUrl.id !== undefined) return byUrl.id;
    const nonExtActive = tabs.find(
      (t) => t.active && !(typeof t.url === 'string' && t.url.startsWith('chrome-extension://')),
    );
    if (nonExtActive && nonExtActive.id !== undefined) return nonExtActive.id;
    const anyNonExt = [...tabs]
      .reverse()
      .find((t) => !(typeof t.url === 'string' && t.url.startsWith('chrome-extension://')));
    if (anyNonExt && anyNonExt.id !== undefined) return anyNonExt.id;
    throw new Error(`No matching tab found for prefix=${prefix ?? 'any'}`);
  }, urlPrefix);
}

export async function selectTextInElement(
  page: Page,
  selector: string,
  substring?: string,
): Promise<string> {
  return page.evaluate(
    ({ sel, sub }) => {
      const el = document.querySelector(sel);
      if (!el) throw new Error(`Missing element ${sel}`);
      const range = document.createRange();
      const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
      const firstNode = walker.nextNode();
      if (!firstNode || !firstNode.textContent) {
        throw new Error(`No text node in ${sel}`);
      }
      if (sub) {
        const idx = firstNode.textContent.indexOf(sub);
        if (idx < 0) throw new Error(`Substring "${sub}" not found in ${sel}`);
        range.setStart(firstNode, idx);
        range.setEnd(firstNode, idx + sub.length);
      } else {
        range.selectNodeContents(el);
      }
      const selObj = window.getSelection();
      if (!selObj) throw new Error('window.getSelection unavailable');
      selObj.removeAllRanges();
      selObj.addRange(range);
      return selObj.toString();
    },
    { sel: selector, sub: substring },
  );
}

export async function completeM0Onboarding(popup: Page): Promise<void> {
  const notNow = popup.getByRole('button', { name: 'Not now' });
  if (await notNow.isVisible({ timeout: 1500 }).catch(() => false)) {
    await notNow.click();
  }
}

export async function readAllExtensionStorage(
  worker: Worker,
): Promise<{ local: Record<string, unknown>; session: Record<string, unknown> }> {
  return worker.evaluate(async () => {
    const g = globalThis as unknown as {
      chrome: {
        storage: {
          local: { get: (keys: null) => Promise<Record<string, unknown>> };
          session?: { get: (keys: null) => Promise<Record<string, unknown>> };
        };
      };
    };
    const local = await g.chrome.storage.local.get(null);
    const session = g.chrome.storage.session ? await g.chrome.storage.session.get(null) : {};
    return { local, session };
  });
}
