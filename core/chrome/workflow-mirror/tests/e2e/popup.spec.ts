import { BUTLER_EXTENSION_ID } from '../../src/contracts/identity';
import { expect, test } from './fixtures';

const SHOTS = process.env.BUTLER_SCREENSHOTS;

/** Saves a settled screenshot of the popup itself when BUTLER_SCREENSHOTS points at a directory. */
async function shoot(page: import('@playwright/test').Page, name: string) {
  if (!SHOTS) return;
  await page.waitForTimeout(900);
  await page.locator('#root').screenshot({ path: `${SHOTS}/${name}.png` });
}

async function openPopup(context: import('@playwright/test').BrowserContext, extensionId: string) {
  const page = await context.newPage();
  await page.setViewportSize({ width: 620, height: 560 });
  await page.goto(`chrome-extension://${extensionId}/popup.html`);
  return page;
}

test('loads under the pinned extension ID that Butler for Mac allows', ({ extensionId }) => {
  expect(extensionId).toBe(BUTLER_EXTENSION_ID);
});

for (const scheme of ['light', 'dark'] as const) {
  test.describe(`popup (${scheme})`, () => {
    test.use({ colorScheme: scheme });

    test('first run offers a starter set of sites, then lands in listening', async ({ context, extensionId }) => {
      const page = await openPopup(context, extensionId);
      await expect(page.getByRole('heading', { name: 'Where should Butler listen?' })).toBeVisible();
      await expect(page.getByRole('checkbox', { name: 'GitHub' })).toHaveAttribute('aria-checked', 'true');
      await expect(page.getByRole('checkbox', { name: 'Notion' })).toHaveAttribute('aria-checked', 'false');
      await expect(page.getByRole('switch', { name: /Learn my habits/ })).toHaveAttribute('aria-checked', 'false');
      await shoot(page, `onboarding-${scheme}`);

      await page.getByRole('button', { name: 'Not now' }).click();
      await expect(page.getByRole('radio', { name: /Listening/ })).toHaveAttribute('aria-checked', 'true');
      // Playwright's browser has no Butler host installed, so the popup says how to fix that.
      await expect(page.getByRole('status')).toContainText('Open Butler for Mac to connect');
      await expect(page.getByRole('status')).toContainText('Open Butler for Mac once to connect it to this browser.');
      await expect(page.getByRole('button', { name: 'Choose sites' })).toBeVisible();
      await shoot(page, `listening-${scheme}`);
    });

    test('switches to building with the keyboard and back with discard', async ({ context, extensionId }) => {
      const page = await openPopup(context, extensionId);
      await page.getByRole('button', { name: 'Not now' }).click();

      await page.getByRole('radio', { name: /Listening/ }).focus();
      await page.keyboard.press('ArrowRight');
      await expect(page.getByRole('radio', { name: /Building/ })).toHaveAttribute('aria-checked', 'true');
      await expect(page.getByRole('button', { name: 'Save workflow' })).toBeDisabled();
      await shoot(page, `building-${scheme}`);

      await page.getByRole('button', { name: 'Discard' }).click();
      await expect(page.getByRole('radio', { name: /Listening/ })).toHaveAttribute('aria-checked', 'true');
    });

    test('⌘K opens settings, pauses Butler, and Escape closes them', async ({ context, extensionId }) => {
      const page = await openPopup(context, extensionId);
      await page.getByRole('button', { name: 'Not now' }).click();
      await page.keyboard.press('ControlOrMeta+k');

      const sheet = page.getByRole('region', { name: 'Settings' });
      await expect(sheet).toBeVisible();
      await expect(sheet.getByRole('switch', { name: 'Butler is on' })).toBeFocused();
      await page.keyboard.press('ArrowDown');
      await expect(sheet.getByRole('switch', { name: /Learn my habits/ })).toBeFocused();
      await expect(sheet.getByRole('switch', { name: /GitHub/ })).toHaveAttribute('aria-checked', 'false');
      await shoot(page, `settings-${scheme}`);

      await sheet.getByRole('switch', { name: 'Butler is on' }).click();
      await page.keyboard.press('Escape');
      await expect(sheet).toBeHidden();
      await expect(page.getByText('Butler is paused.')).toBeVisible();
      await expect(page.getByRole('radio', { name: /Building/ })).toBeDisabled();
      await shoot(page, `paused-${scheme}`);
    });
  });
}

test('Active Reflection never reports success without Butler for Mac', async ({ context, extensionId }) => {
  const page = await openPopup(context, extensionId);
  await page.getByRole('button', { name: 'Not now' }).click();
  await page.getByRole('button', { name: 'Sent to your Mac' }).click();

  const sheet = page.getByRole('region', { name: 'Sent to your Mac' });
  const action = sheet.getByRole('button', { name: 'Active Reflection', exact: true });
  await expect(action).toBeVisible();
  await action.click();

  // No Mac in this environment: the request can't be sent, so the action stays usable and
  // the popup never claims the editor opened.
  await expect(action).toBeEnabled();
  await expect(page.getByText('Active Reflection opened in Butler for Mac.')).toHaveCount(0);
});
