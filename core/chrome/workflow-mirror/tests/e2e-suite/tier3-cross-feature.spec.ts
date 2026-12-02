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
import { WORKFLOW_MIRROR_ROOT, expect, readBuiltManifest, test } from './fixtures';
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
// Tier 3: Cross-Feature Combinations (24 Pairwise Tests: T3-01 .. T3-24)
// ============================================================================

test.describe('Tier 3: Cross-Feature Pairwise Combinations', () => {
  test('[T3-01][@M1][@tier3] F04 Entry Points x F05 TabContextAdapter excludes password fields during selection capture', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);
    await installRoutes();

    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_SENSITIVE);
    await page.locator('#public-note').selectText();
    const popup = await openPopup();
    const tabId = await getActiveTabId(popup, 'https://www.notion.so');
    const resp = StartWorkflowResponseSchema.parse(
      await sendRuntimeMessage(popup, {
        type: 'start_workflow',
        tabId,
        source: 'context_menu',
        selectionText: 'We agreed to use a phased rollout for onboarding.',
      }),
    );
    expect(resp.ok).toBe(true);
    const snap = await getMockHostSnapshot(serviceWorker);
    expect(JSON.stringify(snap.outboundMessages)).not.toContain('SuperSecret123!');
  });

  test('[T3-02][@M1][@tier3] F05 TabContextAdapter x F06 SessionController drops stale Tab A offer after switch to Tab B', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
    getBadgeState,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();

    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    const popup = await openPopup();
    const tabAId = await getActiveTabId(popup, 'https://www.notion.so');
    await sendRuntimeMessage(popup, { type: 'start_workflow', tabId: tabAId, source: 'toolbar_action' });

    await openFixturePage(context, FIXTURE_URLS.UNMATCHED_ARTICLE);
    await pushMockHostFrame(serviceWorker, buildCandidateOfferEnvelope({ generation: 0 }));
    expect((await getBadgeState()).text).toBe('');
  });

  test('[T3-03][@M1][@tier3] F06 SessionController x F07 Badge & Esc-Safe Popup preserve on Escape and suppress on Dismiss', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
    getBadgeState,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);

    await pushMockHostFrame(
      serviceWorker,
      buildCandidateOfferEnvelope({ generation: 1, candidateId: 'cand_esc_dismiss' }),
    );
    expect((await getBadgeState()).text).toBe('1');

    const popup1 = await openPopup();
    await completeM0Onboarding(popup1);
    await popup1.keyboard.press('Escape');
    expect((await getBadgeState()).text).toBe('1');

    const popup2 = await openPopup();
    await popup2.getByRole('button', { name: /Dismiss suggestion/i }).click();
    expect((await getBadgeState()).text).toBe('');

    await pushMockHostFrame(
      serviceWorker,
      buildCandidateOfferEnvelope({ generation: 1, candidateId: 'cand_esc_dismiss' }),
    );
    expect((await getBadgeState()).text).toBe('');
  });

  test('[T3-04][@M2][@tier3] F03 Least-Privilege Manifest x F12 Scoped Connectors keep baseline minimal on dynamic grant', async ({
    openSidePanel,
  }) => {
    const manifest = readBuiltManifest();
    const baseline = (manifest.permissions as string[]) ?? [];
    expect(baseline).not.toContain('tabs');
    expect(baseline).not.toContain('<all_urls>');

    const sp = await openSidePanel();
    const res = ConnectorPermissionResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'request_connector_permission',
        connectorId: 'linear',
      }),
    );
    expect(res.ok).toBe(true);
  });

  test('[T3-05][@M2][@tier3] F07 Presence Mode Dial x F09 BridgeClient Kill Switch exits Building mode immediately', async ({
    openPopup,
    serviceWorker,
    getBadgeState,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    const popup = await openPopup();
    await completeM0Onboarding(popup);
    await popup.getByRole('radio', { name: /Listening/ }).focus();
    await popup.keyboard.press('ArrowRight');
    await expect(popup.getByRole('radio', { name: /Building/ })).toHaveAttribute('aria-checked', 'true');

    await pushMockHostFrame(
      serviceWorker,
      buildConsentUpdateEnvelope({ enabled: false, consentGeneration: 5 }, 2),
    );
    await expect(popup.getByText('Butler is paused.')).toBeVisible();
    expect((await getBadgeState()).text).toBe('');
  });

  test('[T3-06][@M2][@tier3] F09 BridgeClient x F10 Side Panel forwards edit LearningSignal and updates Audit Trail', async ({
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker, { helloAckLearningEnabled: true });
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);

    const task = buildCanonicalTaskEnvelope();
    await pushMockHostFrame(
      serviceWorker,
      buildBridgeEnvelope('context_event', { taskEnvelope: task }, { generation: 1 }),
    );
    const sp = await openSidePanel();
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
      decision: 'approve',
    });

    await expect
      .poll(async () => {
        const snap = await getMockHostSnapshot(serviceWorker);
        return snap.outboundMessages.find((m) => {
          const msg = m as { type?: string; payload?: unknown };
          return (
            (msg.type === 'preview_decision' || msg.type === 'execute_action') &&
            JSON.stringify(msg.payload ?? {}).includes('Sam')
          );
        });
      })
      .toBeTruthy();

    const state = SidePanelStateSchema.parse(
      await sendRuntimeMessage(sp, { type: 'get_sidepanel_state', taskId: task.task_id }),
    );
    expect(state.activeTask?.audit.length ?? 0).toBeGreaterThanOrEqual(2);
  });

  test('[T3-07][@M2][@tier3] F10 Side Panel x F11 ChromeActionRunner stages draft with butlerInitiated: true', async ({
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
        candidateId: 'cand_t3_07',
        action: 'stage-draft',
        tabId,
        targetRef: FIXTURE_URLS.LINEAR_ISSUE,
        draftContent: 'Updated Q3 onboarding milestone to Dec 15.',
        generation: 1,
        butlerInitiated: true,
      }),
    );

    await expect(linearPage.locator('#draft-textarea')).toHaveValue(
      'Updated Q3 onboarding milestone to Dec 15.',
    );
    const snap = await getMockHostSnapshot(serviceWorker);
    const actionRes = snap.outboundMessages.find(
      (m) => (m as { type?: string }).type === 'action_result',
    );
    expect(actionRes).toBeTruthy();
    expect(toOpenResult(BridgeEnvelopeSchema.parse(actionRes)).butlerInitiated).toBe(true);
  });

  test('[T3-08][@M2][@tier3] F11 ChromeActionRunner x F06 SessionController TOCTOU returns stale-context', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);
    await installRoutes();

    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    const popup = await openPopup();
    const tabId = await getActiveTabId(popup, 'https://www.notion.so');
    await page.goto(FIXTURE_URLS.UNMATCHED_ARTICLE, { waitUntil: 'domcontentloaded' });

    await pushMockHostFrame(
      serviceWorker,
      buildExecuteActionEnvelope({
        candidateId: 'cand_t3_08',
        action: 'stage-draft',
        tabId,
        targetRef: FIXTURE_URLS.NOTION_MEETING_NOTE,
        draftContent: 'Stale write',
        generation: 0,
        butlerInitiated: true,
      }),
    );

    await new Promise((r) => setTimeout(r, 300));
    const snap = await getMockHostSnapshot(serviceWorker);
    const result = snap.outboundMessages.find(
      (m) => (m as { type?: string }).type === 'action_result',
    ) as { payload?: { status?: string } } | undefined;
    expect(result?.payload?.status).toBe('stale-context');
  });

  test('[T3-09][@M2][@tier3] F10 Side Panel x F13 Vertical Schema Rules blocks write on schema drift', async ({
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);
    const blockedTask = buildCanonicalTaskEnvelope({ status: 'blocked' });
    await pushMockHostFrame(
      serviceWorker,
      buildBridgeEnvelope('context_event', { taskEnvelope: blockedTask }, { generation: 1 }),
    );
    const sp = await openSidePanel();
    await expect(sp.getByRole('button', { name: 'Approve' })).toBeDisabled();
    const snap = await getMockHostSnapshot(serviceWorker);
    expect(
      snap.outboundMessages.filter((m) => (m as { type?: string }).type === 'execute_action'),
    ).toHaveLength(0);
  });

  test('[T3-10][@M3][@tier3] F10 Side Panel x F14 CSS.highlights highlights citation with zero wrapper nodes', async ({
    context,
    installRoutes,
    openSidePanel,
  }) => {
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    const wrappersBefore = await page.locator('span, mark').count();
    const sp = await openSidePanel();

    const res = RenderAnchorsResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'render_anchors',
        generation: 1,
        anchors: [
          {
            id: 'cite_owner_t3',
            label: 'Owner',
            anchor: buildW3CAnchor('Ana owns the rollout plan.', '', '', 1),
          },
        ],
      }),
    );
    expect(res.renderedIds).toEqual(['cite_owner_t3']);
    expect(await page.locator('span, mark').count()).toBe(wrappersBefore);
  });

  test('[T3-11][@M3][@tier3] F14 CSS.highlights x F15 Fail-Closed W3CAnchor clears on ambiguous edit', async ({
    context,
    installRoutes,
    openSidePanel,
  }) => {
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_AMBIGUOUS_PROSE);
    const sp = await openSidePanel();

    const res1 = RenderAnchorsResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'render_anchors',
        generation: 1,
        anchors: [
          {
            id: 'occ_1',
            label: 'Rollout',
            anchor: buildW3CAnchor('phased rollout', 'Alpha team reviewed the ', ' timeline.', 1),
          },
        ],
      }),
    );
    expect(res1.renderedIds).toEqual(['occ_1']);

    await page.evaluate(() => {
      const p1 = document.getElementById('first-occ');
      const p2 = document.getElementById('second-occ');
      if (p1 && p2) {
        p1.textContent = 'Shared team reviewed the phased rollout timeline.';
        p2.textContent = 'Shared team reviewed the phased rollout timeline.';
      }
    });
    await page.waitForTimeout(400);
    const recheck = RenderAnchorsResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'render_anchors',
        generation: 1,
        anchors: [
          {
            id: 'occ_1',
            label: 'Rollout',
            anchor: buildW3CAnchor('phased rollout', 'Alpha team reviewed the ', ' timeline.', 1),
          },
        ],
      }),
    );
    expect(recheck.renderedIds).toEqual([]);
    expect(recheck.failedIds).toContain('occ_1');
  });

  test('[T3-12][@M3][@tier3] F15 W3CAnchor x F16 Butler: Inspect Selection stays silent on drag then anchors on invoke', async ({
    context,
    installRoutes,
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);
    await installRoutes();

    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    await selectTextInElement(page, '#p-risk', 'The vendor API access is still pending.');
    await page.waitForTimeout(300);
    expect((await getMockHostSnapshot(serviceWorker)).outboundMessages).toEqual([]);

    const sp = await openSidePanel();
    const tabId = await getActiveTabId(sp, 'https://www.notion.so');
    const inspected = InspectSelectionResponseSchema.parse(
      await sendRuntimeMessage(sp, { type: 'inspect_selection', tabId }),
    );
    expect(inspected.ok).toBe(true);
    expect(inspected.anchor).toBeTruthy();

    const rendered = RenderAnchorsResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'render_anchors',
        generation: 1,
        anchors: [{ id: 'inspected', label: 'Selection', anchor: inspected.anchor! }],
      }),
    );
    expect(rendered.renderedIds).toEqual(['inspected']);
  });

  test('[T3-13][@M3][@tier3] F14 CSS.highlights x F20 Off-Keystroke Typing Latency preserves fast typing', async ({
    context,
    installRoutes,
    openSidePanel,
  }) => {
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_LARGE_EDITOR);
    const sp = await openSidePanel();
    await sendRuntimeMessage(sp, {
      type: 'render_anchors',
      generation: 1,
      anchors: [
        {
          id: 'large_cite',
          label: 'Owner',
          anchor: buildW3CAnchor('Ana owns the rollout plan.', '', '', 1),
        },
      ],
    });
    await page.locator('#large-editor').focus();
    const t0 = performance.now();
    await page.keyboard.type('Typing 100 chars smoothly without synchronous keystroke overhead.', { delay: 1 });
    expect(performance.now() - t0).toBeLessThan(2_000);
  });

  test.describe('T3-14 Dark & ForcedColors A11y', () => {
    test.use({ colorScheme: 'dark', forcedColors: 'active' });

    test('[T3-14][@M3][@tier3] F07 Candidate Popup x F17 WCAG 2.2 passes axe-core and target sizes at 200% zoom', async ({
      openPopup,
    }) => {
      const popup = await openPopup();
      await completeM0Onboarding(popup);
      await popup.evaluate(() => {
        document.documentElement.style.zoom = '2';
      });
      const results = await new AxeBuilder({ page: popup }).analyze();
      const serious = results.violations.filter(
        (v) => v.impact === 'serious' || v.impact === 'critical',
      );
      expect(serious).toEqual([]);

      const boxes = await popup.evaluate(() => {
        const els = Array.from(document.querySelectorAll('button, [role="switch"], [role="radio"]'));
        return els
          .map((el) => {
            const rect = el.getBoundingClientRect();
            return {
              label: el.textContent?.trim() || el.getAttribute('aria-label') || el.tagName,
              width: rect.width,
              height: rect.height,
            };
          })
          .filter((b) => b.width > 0 && b.height > 0);
      });
      expect(boxes.length).toBeGreaterThan(0);
      for (const box of boxes) {
        expect(box.width, `${box.label} width`).toBeGreaterThanOrEqual(24);
        expect(box.height, `${box.label} height`).toBeGreaterThanOrEqual(24);
      }
      const overflow = await popup.evaluate(
        () => document.documentElement.scrollWidth > document.documentElement.clientWidth,
      );
      expect(overflow).toBe(false);
    });
  });

  test('[T3-15][@M3][@tier3] F10 Side Panel x F17 WCAG 2.2 keyboard-only traversal at 200% zoom', async ({
    openSidePanel,
  }) => {
    const sp = await openSidePanel({ width: 320, height: 640 });
    await sp.evaluate(() => {
      document.documentElement.style.zoom = '2';
    });
    const overflow = await sp.evaluate(
      () => document.documentElement.scrollWidth > document.documentElement.clientWidth,
    );
    expect(overflow).toBe(false);
    await sp.keyboard.press('Tab');
    expect(await sp.evaluate(() => document.activeElement?.tagName ?? '')).not.toBe('BODY');
  });

  test('[T3-16][@M3][@tier3] F12 Scoped Connectors x F16 Butler: Inspect Selection works on Notion and example.com', async ({
    context,
    installRoutes,
    openSidePanel,
  }) => {
    await installRoutes();
    const sp = await openSidePanel();
    const notionStatus = ConnectorStatusResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'get_connector_status',
        url: FIXTURE_URLS.NOTION_MEETING_NOTE,
      }),
    );
    expect(notionStatus.badge.matched).toBe(true);

    const exPage = await openFixturePage(context, FIXTURE_URLS.UNMATCHED_MEETING);
    await selectTextInElement(exPage, '#unmatched-p', 'The vendor API access is still pending.');
    const tabId = await getActiveTabId(sp);
    const inspected = InspectSelectionResponseSchema.parse(
      await sendRuntimeMessage(sp, { type: 'inspect_selection', tabId }),
    );
    expect(inspected.ok).toBe(true);
  });

  test('[T3-17][@M4][@tier3] F06 SessionController x F18 SW Sleep/Wake restores dismissal suppression', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
    getBadgeState,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);

    await pushMockHostFrame(
      serviceWorker,
      buildCandidateOfferEnvelope({ generation: 1, candidateId: 'cand_sleep_keep' }),
    );
    const popup = await openPopup();
    await sendRuntimeMessage(popup, {
      type: 'popup_decision',
      decision: 'dismiss',
      candidateId: 'cand_sleep_keep',
      generation: 1,
    });
    await clearMockHostOutbound(serviceWorker);
    await triggerMockHostDisconnect(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await pushMockHostFrame(
      serviceWorker,
      buildCandidateOfferEnvelope({ generation: 1, candidateId: 'cand_sleep_keep' }),
    );
    expect((await getBadgeState()).text).toBe('');
  });

  test('[T3-18][@M4][@tier3] F09 BridgeClient x F18 SW Sleep/Wake re-handshakes and adopts Mac generation', async ({
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker, { autoHelloAck: true, helloAckGeneration: 4 });
    await waitForMockHostHello(serviceWorker, 5_000);
    await triggerMockHostDisconnect(serviceWorker);

    await installMockNativeHost(serviceWorker, { autoHelloAck: true, helloAckGeneration: 6 });
    const snap = await waitForMockHostHello(serviceWorker, 5_000);
    expect(snap.activePorts).toBe(1);

    const popup = await openPopup();
    const state = PopupStateResponseSchema.parse(
      await sendRuntimeMessage(popup, { type: 'get_popup_state' }),
    );
    expect(state.generation).toBeGreaterThanOrEqual(6);
  });

  test('[T3-19][@M4][@tier3] F09 BridgeClient x F19 macOS-Offline transitions silently then recovers cleanly', async ({
    openPopup,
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

    await installMockNativeHost(serviceWorker, { autoHelloAck: true, helloAckGeneration: 2 });
    await waitForMockHostHello(serviceWorker, 25_000);
    await expect(popup.getByRole('status')).toContainText('Settings synced with Butler for Mac');
  });

  test('[T3-20][@M4][@tier3] F10 Side Panel x F19 macOS-Offline Mid-Approval blocks write safely', async ({
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    const task = buildCanonicalTaskEnvelope();
    await pushMockHostFrame(
      serviceWorker,
      buildBridgeEnvelope('context_event', { taskEnvelope: task }, { generation: 1 }),
    );
    await triggerMockHostDisconnect(serviceWorker);

    const sp = await openSidePanel();
    const res = await sendRuntimeMessage<{ ok: boolean }>(sp, {
      type: 'sidepanel_decision',
      taskId: task.task_id,
      decision: 'approve',
    });
    expect(res.ok).toBe(false);
    await expect(sp.getByText(/companion is not running|offline/i)).toBeVisible();
  });

  test('[T3-21][@M4][@tier3] F13 Vertical Gate x F20 Privacy & Log Hygiene keeps logs and storage clean', async ({
    context,
    installRoutes,
    openSidePanel,
    serviceWorker,
  }) => {
    const swLogs: string[] = [];
    serviceWorker.on('console', (m) => swLogs.push(m.text()));
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);

    const sp = await openSidePanel();
    const task = buildCanonicalTaskEnvelope();
    await pushMockHostFrame(
      serviceWorker,
      buildBridgeEnvelope('context_event', { taskEnvelope: task }, { generation: 1 }),
    );
    await sp.getByRole('button', { name: 'Approve' }).click();

    expect(swLogs.join('\n')).not.toContain('client-call-dec-1');
    const stored = await readAllExtensionStorage(serviceWorker);
    expect(JSON.stringify(stored)).not.toContain('SuperSecret123!');
  });

  test('[T3-22][@M4][@tier3] F07 Popup Open Latency x F20 Benchmark stays under 150ms for pre-cached candidate', async ({
    context,
    extensionId,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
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
  });

  test('[T3-23][@M4][@tier3] F03 Manifest x F21 CWS Zip vs Dev Unpacked builds maintain key parity rules', () => {
    const bunBin = resolveBunBinary();
    const res = runCli(bunBin, ['run', 'package:cws'], WORKFLOW_MIRROR_ROOT);
    expect(res.status, res.stderr || res.stdout).toBe(0);

    const devManifest = readBuiltManifest();
    expect(devManifest.key).toBe(EXTENSION_PUBLIC_KEY);
    expect(BUTLER_EXTENSION_ID).toBe('copcmgjiilhjekhdfafomgmflmjddaoj');

    const outputDir = path.join(WORKFLOW_MIRROR_ROOT, '.output');
    const cwsZip = fs.readdirSync(outputDir).find((f) => f.endsWith('.zip') && f.includes('cws'));
    expect(cwsZip).toBeTruthy();
    const unzipped = runCli(
      'unzip',
      ['-p', path.join(outputDir, cwsZip ?? ''), 'manifest.json'],
      WORKFLOW_MIRROR_ROOT,
    );
    const pkgManifest = JSON.parse(unzipped.stdout) as Record<string, unknown>;
    expect(pkgManifest.key).toBeUndefined();
  });

  test('[T3-24][@M4][@tier3] F05 Presence Hybrid Listening x F12 Linear/Notion origins isolate ungranted sites', async ({
    context,
    installRoutes,
    openPopup,
  }) => {
    await installRoutes();
    const linearPage = await openFixturePage(context, FIXTURE_URLS.LINEAR_ISSUE);
    const popup = await openPopup();
    await completeM0Onboarding(popup);
    expect(await linearPage.locator('#butler-presence').count()).toBe(0);

    const notionPage = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    expect(await notionPage.locator('#butler-presence').count()).toBe(0);

    await openFixturePage(context, FIXTURE_URLS.UNMATCHED_ARTICLE);
    await expect(popup.getByText('Another site')).toBeVisible();
  });
});
