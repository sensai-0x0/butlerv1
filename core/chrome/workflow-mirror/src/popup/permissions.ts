import { browser } from 'wxt/browser';
import { originsForSites } from '@/core/sites';

/**
 * Requests host access for the chosen presets. Must be called directly from a click
 * handler (Chrome requires a user gesture). The background also listens for
 * `permissions.onAdded`, so state stays correct even if Chrome closes the popup
 * while its prompt is open.
 */
export async function requestSites(siteIds: readonly string[]): Promise<boolean> {
  const origins = originsForSites(siteIds);
  if (origins.length === 0) return true;
  try {
    return await browser.permissions.request({ origins });
  } catch {
    return false;
  }
}

export async function releaseSites(siteIds: readonly string[]): Promise<boolean> {
  const origins = originsForSites(siteIds);
  if (origins.length === 0) return true;
  try {
    return await browser.permissions.remove({ origins });
  } catch {
    return false;
  }
}
