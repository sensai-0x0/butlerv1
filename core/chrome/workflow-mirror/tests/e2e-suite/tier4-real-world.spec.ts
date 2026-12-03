import fs from 'node:fs';
import path from 'node:path';
import AxeBuilder from '@axe-core/playwright';
import { BridgeEnvelopeSchema, toOpenResult } from '../../src/contracts/bridge';
import { BUTLER_EXTENSION_ID, EXTENSION_PUBLIC_KEY } from '../../src/contracts/identity';
import {
  ConnectorPermissionResponseSchema,
  ConnectorStatusResponseSchema,
  InspectSelectionResponseSchema,
  PopupStateResponseSchema,
  RenderAnchorsResponseSchema,
  SidePanelStateSchema,
  StartWorkflowResponseSchema,
} from '../../src/contracts/runtime-messages';
import { REPO_ROOT, WORKFLOW_MIRROR_ROOT, expect, readBuiltManifest, test } from './fixtures';
import { FIXTURE_URLS } from './fixtures-html';
import {
  buildBridgeEnvelope,
  buildCandidateOfferEnvelope,
  buildCanonicalTaskEnvelope,
  buildConsentUpdateEnvelope,
  buildExecuteActionEnvelope,
  buildW3CAnchor,
  clearMockHostOutbound,
  getMockHostSnapshot,
  installMockNativeHost,
  pushMockHostFrame,
  triggerMockHostDisconnect,
  waitForMockHostHello,
} from './mock-bridge';
import {
  completeM0Onboarding,
  getActiveTabId,
  openFixturePage,
  readAllExtensionStorage,
  resolveBunBinary,
  runCli,
  selectTextInElement,
  sendRuntimeMessage,
} from './test-helpers';

// ============================================================================
// Tier 4: Real-World Application Scenarios (12 End-to-End Journeys: T4-01..12)
// ============================================================================

test.describe('Tier 4: Real-World Knowledge-Worker Scenarios', () => {
  test('[T4-01][@M4][@tier4] North-Star Meeting Note to Q3 customer onboarding Update across Notion and Linear', async ({
    context,
    installRoutes,
    openSidePanel,
    serviceWorker,
  }) => {
    const started = Date.now();
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);
    await installRoutes();

    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    const wrappersBefore = await page.locator('span, mark').count();
    const selected = await selectTextInElement(page, '#meeting-note');

    const sp = await openSidePanel();
    const tabId = await getActiveTabId(sp, 'https://www.notion.so');
    const startResp = StartWorkflowResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'start_workflow',
        tabId,
        source: 'context_menu',
        selectionText: selected,
      }),
    );
    expect(startResp.ok).toBe(true);

    const task = buildCanonicalTaskEnvelope({ task_id: startResp.taskId ?? 'task_t4_01' });
    await pushMockHostFrame(
      serviceWorker,
      buildBridgeEnvelope('context_event', { taskEnvelope: task }, { generation: 1 }),
    );
    await expect(sp.getByText('Meeting note to project update')).toBeVisible();
    await expect(sp.getByText('Q3 customer onboarding')).toBeVisible();

    const renderRes = RenderAnchorsResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'render_anchors',
        generation: 1,
        anchors: [
          {
            id: 't4_owner',
            label: 'Owner',
            anchor: buildW3CAnchor('Ana owns the rollout plan.', '', '', 1),
          },
        ],
      }),
    );
    expect(renderRes.renderedIds).toContain('t4_owner');
    expect(await page.locator('span, mark').count()).toBe(wrappersBefore);

    await sp.getByRole('button', { name: 'Approve' }).click();
    expect(Date.now() - started).toBeLessThan(180_000);
  });

  test('[T4-02][@M4][@tier4] Correction-driven learning and partial approval on ambiguous meeting note', async ({
    context,
    installRoutes,
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_AMBIGUOUS_PROSE);
    await selectTextInElement(page, '#ambig-owner', 'Owner could be Alex or Sam for this phase.');

    const sp = await openSidePanel();
    const tabId = await getActiveTabId(sp, 'https://www.notion.so');
    const inspected = InspectSelectionResponseSchema.parse(
      await sendRuntimeMessage(sp, { type: 'inspect_selection', tabId }),
    );
    expect(inspected.ok).toBe(true);

    const task = buildCanonicalTaskEnvelope({ task_id: 'task_t4_02' });
    await pushMockHostFrame(
      serviceWorker,
      buildBridgeEnvelope('context_event', { taskEnvelope: task }, { generation: 1 }),
    );

    await sendRuntimeMessage(sp, {
      type: 'edit_plan',
      taskId: task.task_id,
      operation: 'edit_field',
      field: 'Owner',
      proposedValue: 'Sam',
    });
    await sendRuntimeMessage(sp, {
      type: 'sidepanel_decision',
      taskId: task.task_id,
      stepId: 'step_update_db',
      decision: 'approve',
    });
    await sendRuntimeMessage(sp, {
      type: 'sidepanel_decision',
      taskId: task.task_id,
      stepId: 'step_create_issue',
      decision: 'reject',
    });

    const state = SidePanelStateSchema.parse(
      await sendRuntimeMessage(sp, { type: 'get_sidepanel_state', taskId: task.task_id }),
    );
    expect(state.activeTask?.plan.find((s) => s.step_id === 'step_create_issue')?.status).toBe('skipped');
  });

  test('[T4-03][@M4][@tier4] Quiet notice -> Escape deferral -> return and Dismiss stale across tabs', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
    getBadgeState,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);
    await installRoutes();

    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    await page.locator('#note-textarea').focus();
    await page.keyboard.type(' Checking notes.');
    expect((await getMockHostSnapshot(serviceWorker)).outboundMessages).toEqual([]);

    await pushMockHostFrame(
      serviceWorker,
      buildCandidateOfferEnvelope({ generation: 1, candidateId: 'cand_t4_03' }),
    );
    expect((await getBadgeState()).text).toBe('1');
    expect(await page.evaluate(() => document.activeElement?.id)).toBe('note-textarea');

    const popup1 = await openPopup();
    await completeM0Onboarding(popup1);
    await popup1.keyboard.press('Escape');
    expect((await getBadgeState()).text).toBe('1');

    const popup2 = await openPopup();
    await popup2.getByRole('button', { name: /Dismiss suggestion/i }).click();
    expect((await getBadgeState()).text).toBe('');
  });

  test('[T4-04][@M4][@tier4] Drafting a Linear issue update safely without auto-submitting comment form', async ({
    context,
    installRoutes,
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);
    await installRoutes();

    const linearPage = await openFixturePage(context, FIXTURE_URLS.LINEAR_ISSUE);
    const sp = await openSidePanel();
    const tabId = await getActiveTabId(sp, 'https://linear.app');

    await pushMockHostFrame(
      serviceWorker,
      buildExecuteActionEnvelope({
        candidateId: 'cand_t4_04',
        action: 'stage-draft',
        tabId,
        targetRef: FIXTURE_URLS.LINEAR_ISSUE,
        draftContent: 'Phased rollout confirmed; Ana leads rollout, Dec 15 milestone.',
        generation: 1,
        butlerInitiated: true,
      }),
    );

    await expect(linearPage.locator('#draft-textarea')).toHaveValue(
      'Phased rollout confirmed; Ana leads rollout, Dec 15 milestone.',
    );
    const submitCount = await linearPage.evaluate(
      () => (window as unknown as { __butlerSubmitCount: number }).__butlerSubmitCount,
    );
    expect(submitCount).toBe(0);

    const snap = await getMockHostSnapshot(serviceWorker);
    const resEnv = snap.outboundMessages.find((m) => (m as { type?: string }).type === 'action_result');
    expect(resEnv).toBeTruthy();
    expect(toOpenResult(BridgeEnvelopeSchema.parse(resEnv)).butlerInitiated).toBe(true);
  });

  test('[T4-05][@M4][@tier4] Schema drift and prompt-injection red-team defense mid-workflow', async ({
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);

    await pushMockHostFrame(
      serviceWorker,
      buildExecuteActionEnvelope({
        candidateId: 'cand_inject',
        action: 'open-allowlisted-url',
        targetRef: 'javascript:void(0)',
        generation: 1,
        butlerInitiated: true,
      }),
    );

    const blockedTask = buildCanonicalTaskEnvelope({
      task_id: 'task_t4_05',
      status: 'blocked',
      plan: [
        {
          ...buildCanonicalTaskEnvelope().plan[2]!,
          tool: 'email.send',
          status: 'failed',
        },
      ],
    });
    await pushMockHostFrame(
      serviceWorker,
      buildBridgeEnvelope('context_event', { taskEnvelope: blockedTask }, { generation: 2 }),
    );

    const sp = await openSidePanel();
    await expect(sp.getByRole('button', { name: 'Approve' })).toBeDisabled();

    const snap = await getMockHostSnapshot(serviceWorker);
    const actionRes = snap.outboundMessages.find(
      (m) => (m as { type?: string }).type === 'action_result',
    ) as { payload?: { status?: string } } | undefined;
    expect(actionRes?.payload?.status).toBe('rejected-target');
  });

  test('[T4-06][@M4][@tier4] Live editing prose causes fail-closed W3C re-anchoring on ambiguity', async ({
    context,
    installRoutes,
    openSidePanel,
  }) => {
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_AMBIGUOUS_PROSE);
    const sp = await openSidePanel();

    const rendered = RenderAnchorsResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'render_anchors',
        generation: 1,
        anchors: [
          {
            id: 't4_06_anchor',
            label: 'Decision',
            anchor: buildW3CAnchor('phased rollout', 'Alpha team reviewed the ', ' timeline.', 1),
          },
        ],
      }),
    );
    expect(rendered.renderedIds).toEqual(['t4_06_anchor']);

    await page.evaluate(() => {
      const p1 = document.getElementById('first-occ');
      const p2 = document.getElementById('second-occ');
      if (p1 && p2) {
        p1.textContent = 'Duplicate phased rollout sentence.';
        p2.textContent = 'Duplicate phased rollout sentence.';
      }
    });
    await page.waitForTimeout(400);
    const recheck = RenderAnchorsResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'render_anchors',
        generation: 1,
        anchors: [
          {
            id: 't4_06_anchor',
            label: 'Decision',
            anchor: buildW3CAnchor('phased rollout', 'Alpha team reviewed the ', ' timeline.', 1),
          },
        ],
      }),
    );
    expect(recheck.renderedIds).toEqual([]);
    expect(recheck.failedIds).toContain('t4_06_anchor');
  });

  test('[T4-07][@M4][@tier4] SW termination and Mac companion restart mid-task recovers cleanly', async ({
    openPopup,
    openSidePanel,
    serviceWorker,
    getBadgeState,
  }) => {
    test.setTimeout(60_000);
    await installMockNativeHost(serviceWorker, { emitMacUnavailableOnConnect: true });
    await waitForMockHostHello(serviceWorker, 10_000);
    expect((await getBadgeState()).text).toBe('');

    const popup = await openPopup();
    await completeM0Onboarding(popup);
    await expect(popup.getByRole('status')).toContainText(
      /Butler desktop companion is not running|Butler for Mac isn’t running/,
    );

    await triggerMockHostDisconnect(serviceWorker);
    await installMockNativeHost(serviceWorker, { autoHelloAck: true, helloAckGeneration: 10 });
    await waitForMockHostHello(serviceWorker, 25_000);

    const sp = await openSidePanel();
    const state = SidePanelStateSchema.parse(
      await sendRuntimeMessage(sp, { type: 'get_sidepanel_state' }),
    );
    expect(state.connected).toBe(true);
    expect(state.generation).toBeGreaterThanOrEqual(10);
  });

  test('[T4-08][@M4][@tier4] Remote kill-switch and privacy purge clears badges, building mode, and transient storage', async ({
    context,
    installRoutes,
    openPopup,
    openSidePanel,
    serviceWorker,
    getBadgeState,
  }) => {
    await installMockNativeHost(serviceWorker, { helloAckLearningEnabled: true });
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    const selected = await selectTextInElement(page, '#p-owner', 'Ana owns the rollout plan.');

    const popup = await openPopup();
    await completeM0Onboarding(popup);
    const tabId = await getActiveTabId(popup, 'https://www.notion.so');
    await sendRuntimeMessage(popup, {
      type: 'start_workflow',
      tabId,
      source: 'context_menu',
      selectionText: selected,
    });
    const task = buildCanonicalTaskEnvelope({ task_id: 'task_t4_08_purge' });
    await pushMockHostFrame(
      serviceWorker,
      buildBridgeEnvelope('context_event', { taskEnvelope: task }, { generation: 1 }),
    );
    await pushMockHostFrame(serviceWorker, buildCandidateOfferEnvelope({ generation: 1 }));
    expect((await getBadgeState()).text).toBe('1');

    const sp = await openSidePanel();
    const beforeState = SidePanelStateSchema.parse(
      await sendRuntimeMessage(sp, { type: 'get_sidepanel_state', taskId: task.task_id }),
    );
    expect(beforeState.activeTask?.task_id).toBe(task.task_id);

    await popup.bringToFront();
    await popup.getByRole('radio', { name: /Listening/ }).focus();
    await popup.keyboard.press('ArrowRight');

    await pushMockHostFrame(
      serviceWorker,
      buildConsentUpdateEnvelope({ enabled: false, learningEnabled: false, consentGeneration: 99 }, 5),
    );
    expect((await getBadgeState()).text).toBe('');
    await expect(popup.getByText('Butler is paused.')).toBeVisible();
    const afterState = SidePanelStateSchema.parse(
      await sendRuntimeMessage(sp, { type: 'get_sidepanel_state', taskId: task.task_id }),
    );
    expect(afterState.enabled).toBe(false);
    expect(afterState.activeTask).toBeNull();
    const stored = await readAllExtensionStorage(serviceWorker);
    expect(JSON.stringify(stored)).not.toContain('Ana owns the rollout plan.');
  });

  test.describe('T4-09 Keyboard & Screen-Reader A11y Journey', () => {
    test.use({ colorScheme: 'dark', forcedColors: 'active' });

    test('[T4-09][@M4][@tier4] Keyboard-only and screen-reader accessibility journey at 200% zoom', async ({
      openPopup,
      openSidePanel,
    }) => {
      const popup = await openPopup();
      await popup.evaluate(() => {
        document.documentElement.style.zoom = '2';
      });
      await popup.getByRole('button', { name: 'Not now' }).focus();
      await popup.keyboard.press('Enter');
      await popup.getByRole('radio', { name: /Listening/ }).focus();
      await popup.keyboard.press('ArrowRight');
      await expect(popup.getByRole('radio', { name: /Building/ })).toHaveAttribute('aria-checked', 'true');

      const popupAxe = await new AxeBuilder({ page: popup }).analyze();
      expect(popupAxe.violations.filter((v) => v.impact === 'critical')).toEqual([]);

      const sp = await openSidePanel({ width: 320, height: 640 });
      await sp.evaluate(() => {
        document.documentElement.style.zoom = '2';
      });
      const spAxe = await new AxeBuilder({ page: sp }).analyze();
      expect(spAxe.violations.filter((v) => v.impact === 'critical')).toEqual([]);
      const overflow = await sp.evaluate(
        () => document.documentElement.scrollWidth > document.documentElement.clientWidth,
      );
      expect(overflow).toBe(false);
    });
  });

  test('[T4-10][@M4][@tier4] Presence onboarding -> selective site grant -> workflow building and save', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    await installRoutes();
    const popup = await openPopup();
    await expect(popup.getByRole('heading', { name: 'Where should Butler listen?' })).toBeVisible();
    await expect(popup.getByRole('checkbox', { name: 'GitHub' })).toHaveAttribute('aria-checked', 'true');
    const notionBox = popup.getByRole('checkbox', { name: 'Notion' });
    await notionBox.click();
    await expect(notionBox).toHaveAttribute('aria-checked', 'true');

    await popup.getByRole('button', { name: 'Start listening' }).click();
    await expect(popup.getByRole('radio', { name: /Listening/ })).toHaveAttribute('aria-checked', 'true');

    const permRes = ConnectorPermissionResponseSchema.parse(
      await sendRuntimeMessage(popup, {
        type: 'request_connector_permission',
        connectorId: 'notion',
      }),
    );
    expect(permRes.ok).toBe(true);

    await popup.getByRole('radio', { name: /Listening/ }).focus();
    await popup.keyboard.press('ArrowRight');
    await expect(popup.getByRole('radio', { name: /Building/ })).toHaveAttribute('aria-checked', 'true');
    const saveBtn = popup.getByRole('button', { name: 'Save workflow' });
    await expect(saveBtn).toBeDisabled();

    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    await openFixturePage(context, FIXTURE_URLS.LINEAR_ISSUE);
    await popup.bringToFront();

    await expect(popup.getByLabel('Recorded steps')).toBeVisible();
    await popup.getByPlaceholder('Name this workflow').fill('Meeting to Project Sync');
    await expect(saveBtn).toBeEnabled();
    await saveBtn.click();

    await expect(popup.getByRole('radio', { name: /Listening/ })).toHaveAttribute('aria-checked', 'true');
    const stored = await readAllExtensionStorage(serviceWorker);
    expect(JSON.stringify(stored)).toContain('Meeting to Project Sync');
  });

  test('[T4-11][@M4][@tier4] Multi-tab context switching and password tab privacy isolation', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();

    await openFixturePage(context, FIXTURE_URLS.LINEAR_ISSUE);
    await openFixturePage(context, FIXTURE_URLS.NOTION_SENSITIVE);

    const popup = await openPopup();
    await completeM0Onboarding(popup);
    const bodyText = await popup.locator('body').innerText();
    expect(bodyText).not.toContain('ENG-42');
    expect(bodyText).not.toContain('SuperSecret123!');

    const res = await sendRuntimeMessage<{ ok: boolean; visibleText?: string }>(popup, {
      type: 'capture_page_context',
      generation: 1,
      includeSelection: false,
      includeVisibleText: true,
    });
    expect(res.ok).toBe(true);
    expect(JSON.stringify(res)).toContain('phased rollout');
    expect(JSON.stringify(res)).not.toContain('SuperSecret123!');
    expect(JSON.stringify(res)).not.toContain('HiddenTokenXYZ');
    const state = PopupStateResponseSchema.parse(
      await sendRuntimeMessage(popup, { type: 'get_popup_state' }),
    );
    expect(state.generation).toBeGreaterThanOrEqual(0);
    const statusRes = ConnectorStatusResponseSchema.parse(
      await sendRuntimeMessage(popup, {
        type: 'get_connector_status',
        url: FIXTURE_URLS.LINEAR_ISSUE,
      }),
    );
    expect(statusRes.badge.matched).toBe(true);
  });

  test('[T4-12][@M4][@tier4] Full pre-pilot release gate and CWS vs unpacked build verification', async ({
    context,
    extensionId,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    test.setTimeout(180_000);
    expect(extensionId).toBe(BUTLER_EXTENSION_ID);
    const devManifest = readBuiltManifest();
    expect(devManifest.key).toBe(EXTENSION_PUBLIC_KEY);

    const gateRes = runCli(
      'python3',
      [
        path.join(REPO_ROOT, '.agents/skills/butler-verify-gate/scripts/run_gate.py'),
        '--repo-root',
        REPO_ROOT,
        '--json',
      ],
      REPO_ROOT,
    );
    expect(gateRes.status, gateRes.stderr || gateRes.stdout).toBe(0);

    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);

    const popup = await openPopup();
    await completeM0Onboarding(popup);
    await pushMockHostFrame(serviceWorker, buildCandidateOfferEnvelope({ generation: 1 }));
    await popup.goto('about:blank');

    const t0 = performance.now();
    await popup.goto(`chrome-extension://${extensionId}/popup.html`);
    await popup.getByRole('button', { name: /Open/ }).waitFor({ state: 'visible' });
    expect(performance.now() - t0).toBeLessThan(150);
    await popup.close();

    const bunBin = resolveBunBinary();
    const pkgRes = runCli(bunBin, ['run', 'package:cws'], WORKFLOW_MIRROR_ROOT);
    expect(pkgRes.status, pkgRes.stderr || pkgRes.stdout).toBe(0);

    const outputDir = path.join(WORKFLOW_MIRROR_ROOT, '.output');
    const cwsZip = fs.readdirSync(outputDir).find((f) => f.endsWith('.zip') && f.includes('cws'));
    expect(cwsZip).toBeTruthy();
    const unzipped = runCli(
      'unzip',
      ['-p', path.join(outputDir, cwsZip ?? ''), 'manifest.json'],
      WORKFLOW_MIRROR_ROOT,
    );
    expect(unzipped.status).toBe(0);
    const pkgManifest = JSON.parse(unzipped.stdout) as Record<string, unknown>;
    expect(pkgManifest.key).toBeUndefined();
  });
});
