import { browser } from 'wxt/browser';
import { log } from '@/lib/log';
import { ALL_PRESET_ORIGINS } from '@/core/sites';
import type { CursorConfig } from '@/contracts/messages';

const SCRIPT_ID = 'butler-presence';
/** Output path WXT gives `entrypoints/presence.content/`. */
const SCRIPT_FILE = 'content-scripts/presence.js';

/** Preset origins the user has actually granted. */
export async function grantedOrigins(): Promise<string[]> {
  const { origins = [] } = await browser.permissions.getAll();
  return origins.filter((o) => ALL_PRESET_ORIGINS.includes(o));
}

/**
 * Registers the on-page cursor only for granted origins, so it can never run anywhere
 * the user did not choose. Re-run whenever permissions change.
 */
export async function syncCursorRegistration(enabled: boolean): Promise<void> {
  try {
    const origins = enabled ? await grantedOrigins() : [];
    const existing = await browser.scripting.getRegisteredContentScripts({ ids: [SCRIPT_ID] });
    if (existing.length > 0) await browser.scripting.unregisterContentScripts({ ids: [SCRIPT_ID] });
    if (origins.length === 0) return;
    await browser.scripting.registerContentScripts([
      {
        id: SCRIPT_ID,
        js: [SCRIPT_FILE],
        matches: origins,
        runAt: 'document_idle',
        persistAcrossSessions: true,
      },
    ]);
  } catch (error) {
    log.error('cursor registration failed', error);
  }
}

/** Pushes the current cursor state to every open tab on a granted site. */
export async function broadcastCursor(config: CursorConfig): Promise<void> {
  try {
    const origins = await grantedOrigins();
    if (origins.length === 0) return;
    const tabs = await browser.tabs.query({ url: origins });
    await Promise.all(
      tabs.map((tab) =>
        tab.id === undefined
          ? Promise.resolve()
          : browser.tabs.sendMessage(tab.id, config).catch(() => {
              // Tab has no cursor yet (opened before the grant); it picks up config on load.
            }),
      ),
    );
  } catch (error) {
    log.warn('cursor broadcast failed', error);
  }
}
