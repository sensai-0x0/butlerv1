import { expect, test } from '@playwright/test';
import {
  createSmokeHarness,
  findTabIdByUrl,
  getActionBadgeState,
  openPopupPage,
  sendRuntimeFromExtensionPage,
  type SmokeHarness,
} from './fixtures';

const MEETING_NOTE_SELECTION =
  'Client call — December 1\nWe agreed to use a phased rollout for onboarding.\nAna owns the rollout plan.';

test.describe('Phase 1 Smoke Suite (7 cases)', () => {
  let harness: SmokeHarness;

  test.beforeEach(async () => {
    harness = await createSmokeHarness();
  });

  test.afterEach(async () => {
    await harness.close();
  });

  test('1. typing silence: typing and scrolling trigger zero capture, badge, or DOM wrappers and keep focus', async () => {
    const page = await harness.context.newPage();
    await page.goto(`${harness.baseUrl}/notes/client-call-dec-1`);

    const scratchpad = page.locator('#scratchpad');
    await scratchpad.focus();
    await page.keyboard.type('Follow up with Ana about phased rollout');
    await page.evaluate(() => window.scrollTo(0, 600));
    await page.waitForTimeout(250);

    const badge = await getActionBadgeState(harness.worker);
    expect(badge.text).toBe('');

    const domState = await page.evaluate(() => ({
      activeId: document.activeElement?.id ?? null,
      scratchpadValue: (document.getElementById('scratchpad') as HTMLTextAreaElement | null)?.value ?? '',
      wrapperNodes: document.querySelectorAll('#meeting-note span, #meeting-note mark, #scratchpad span, #scratchpad mark')
        .length,
    }));
    expect(domState.activeId).toBe('scratchpad');
    expect(domState.scratchpadValue).toBe('Follow up with Ana about phased rollout');
    expect(domState.wrapperNodes).toBe(0);
  });

  test('2. badge without focus steal: explicit trigger shows badge 1 and title while #scratchpad keeps focus', async () => {
    const fixturePage = await harness.context.newPage();
    await fixturePage.goto(`${harness.baseUrl}/notes/client-call-dec-1`);
    const tabId = await findTabIdByUrl(harness.worker, `${harness.baseUrl}/notes/client-call-dec-1`);

    // Keep an extension messenger page open in background, then re-focus fixturePage before triggering
    const messenger = await openPopupPage(harness.context, harness.extensionId, tabId, {
      completeOnboarding: true,
    });
    await fixturePage.bringToFront();
    await fixturePage.locator('#scratchpad').focus();

    const beforeFocus = await fixturePage.evaluate(() => ({
      activeId: document.activeElement?.id ?? null,
      hasFocus: document.hasFocus(),
    }));
    expect(beforeFocus.activeId).toBe('scratchpad');
    expect(beforeFocus.hasFocus).toBe(true);

    const startRes = await sendRuntimeFromExtensionPage<{ ok: boolean }>(messenger, {
      type: 'start_workflow',
      tabId,
      source: 'context_menu',
      selectionText: MEETING_NOTE_SELECTION,
    });
    expect(startRes.ok).toBe(true);

    const badge = await getActionBadgeState(harness.worker);
    expect(badge.text).toBe('1');
    expect(badge.title).toBe('Butler: 1 suggestion for this page');

    const afterFocus = await fixturePage.evaluate(() => ({
      activeId: document.activeElement?.id ?? null,
      hasFocus: document.hasFocus(),
    }));
    expect(afterFocus.activeId).toBe('scratchpad');
    expect(afterFocus.hasFocus).toBe(true);
  });

  test('3. Esc recovery preserves candidate: Escape closes popup cleanly while badge stays 1 and reopening still shows candidate', async () => {
    const fixturePage = await harness.context.newPage();
    await fixturePage.goto(`${harness.baseUrl}/notes/client-call-dec-1`);
    const tabId = await findTabIdByUrl(harness.worker, `${harness.baseUrl}/notes/client-call-dec-1`);

    const popup = await openPopupPage(harness.context, harness.extensionId, tabId, {
      completeOnboarding: true,
    });
    await sendRuntimeFromExtensionPage(popup, {
      type: 'start_workflow',
      tabId,
      source: 'context_menu',
      selectionText: MEETING_NOTE_SELECTION,
    });
    await popup.reload();

    await expect(popup.getByText('Q3 customer onboarding')).toBeVisible();
    await expect(popup.getByRole('button', { name: 'Open' })).toBeFocused();

    await popup.keyboard.press('Escape');
    await expect.poll(() => popup.isClosed()).toBe(true);

    const badge = await getActionBadgeState(harness.worker);
    expect(badge.text).toBe('1');

    const reopened = await openPopupPage(harness.context, harness.extensionId, tabId);
    await expect(reopened.getByText('Q3 customer onboarding')).toBeVisible();
    await expect(reopened.getByRole('button', { name: 'Open' })).toBeVisible();
  });

  test('4. single-action Open: Enter executes only displayed open action with butlerInitiated: true and clears badge', async () => {
    const fixturePage = await harness.context.newPage();
    await fixturePage.goto(`${harness.baseUrl}/notes/client-call-dec-1`);
    const tabId = await findTabIdByUrl(harness.worker, `${harness.baseUrl}/notes/client-call-dec-1`);

    const popup = await openPopupPage(harness.context, harness.extensionId, tabId, {
      completeOnboarding: true,
    });
    await sendRuntimeFromExtensionPage(popup, {
      type: 'start_workflow',
      tabId,
      source: 'context_menu',
      selectionText: MEETING_NOTE_SELECTION,
    });
    await popup.reload();

    await expect(popup.getByRole('button', { name: 'Open' })).toBeFocused();
    await popup.keyboard.press('Enter');

    await expect(popup.getByText(/opened/i)).toBeVisible();
    const openAudit = await popup.getAttribute('[data-testid="last-open-result"]', 'data-butler-initiated');
    expect(openAudit).toBe('true');
    expect(harness.context.pages().length).toBe(2);

    const badge = await getActionBadgeState(harness.worker);
    expect(badge.text).toBe('');
  });

  test('5. Dismiss suggestion suppression: ArrowDown + Enter clears badge and suppresses re-evaluation on identical context', async () => {
    const fixturePage = await harness.context.newPage();
    await fixturePage.goto(`${harness.baseUrl}/notes/client-call-dec-1`);
    const tabId = await findTabIdByUrl(harness.worker, `${harness.baseUrl}/notes/client-call-dec-1`);

    const popup = await openPopupPage(harness.context, harness.extensionId, tabId, {
      completeOnboarding: true,
    });
    await sendRuntimeFromExtensionPage(popup, {
      type: 'start_workflow',
      tabId,
      source: 'context_menu',
      selectionText: MEETING_NOTE_SELECTION,
    });
    await popup.reload();

    await expect(popup.getByRole('button', { name: 'Open' })).toBeFocused();
    await popup.keyboard.press('ArrowDown');
    await expect(popup.getByRole('button', { name: 'Dismiss suggestion' })).toBeFocused();
    await popup.keyboard.press('Enter');

    await expect(popup.getByText('No suggestion for this page')).toBeVisible();
    let badge = await getActionBadgeState(harness.worker);
    expect(badge.text).toBe('');

    // Re-evaluating the identical (tabId, origin+path, domVersion) remains suppressed
    await sendRuntimeFromExtensionPage(popup, {
      type: 'start_workflow',
      tabId,
      source: 'context_menu',
      selectionText: MEETING_NOTE_SELECTION,
    });
    await popup.reload();
    await expect(popup.getByText('No suggestion for this page')).toBeVisible();
    badge = await getActionBadgeState(harness.worker);
    expect(badge.text).toBe('');
  });

  test('6. navigation invalidation: navigating to unmatched page clears badge to empty without error UI', async () => {
    const fixturePage = await harness.context.newPage();
    await fixturePage.goto(`${harness.baseUrl}/notes/client-call-dec-1`);
    const tabId = await findTabIdByUrl(harness.worker, `${harness.baseUrl}/notes/client-call-dec-1`);

    const popup = await openPopupPage(harness.context, harness.extensionId, tabId, {
      completeOnboarding: true,
    });
    await sendRuntimeFromExtensionPage(popup, {
      type: 'start_workflow',
      tabId,
      source: 'context_menu',
      selectionText: MEETING_NOTE_SELECTION,
    });
    expect((await getActionBadgeState(harness.worker)).text).toBe('1');

    await fixturePage.goto(`${harness.baseUrl}/handbook/coffee`);
    await expect.poll(async () => (await getActionBadgeState(harness.worker)).text).toBe('');

    const errorCount = await fixturePage.locator('[role="alert"], .butler-toast').count();
    expect(errorCount).toBe(0);
  });

  test('7. unmatched page fallback: Popup displays No suggestion for this page and badge remains empty', async () => {
    const fixturePage = await harness.context.newPage();
    await fixturePage.goto(`${harness.baseUrl}/handbook/coffee`);
    const tabId = await findTabIdByUrl(harness.worker, `${harness.baseUrl}/handbook/coffee`);

    expect((await getActionBadgeState(harness.worker)).text).toBe('');

    const popup = await openPopupPage(harness.context, harness.extensionId, tabId, {
      completeOnboarding: true,
    });
    await popup.getByRole('button', { name: 'Start workflow' }).click();

    await expect(popup.getByText('No suggestion for this page')).toBeVisible();
    expect((await getActionBadgeState(harness.worker)).text).toBe('');
  });
});
