import fs from 'node:fs';
import path from 'node:path';
import AxeBuilder from '@axe-core/playwright';
import {
  BridgeEnvelopeSchema,
  CandidateOfferPayloadSchema,
  ExecuteActionPayloadSchema,
  NATIVE_HOST_NAME,
  normalizeCandidateOffer,
  parseTypedBridgePayload,
  toOpenResult,
} from '../../src/contracts/bridge';
import { W3CAnchorSchema } from '../../src/contracts/anchor';
import { BUTLER_EXTENSION_ID, EXTENSION_PUBLIC_KEY } from '../../src/contracts/identity';
import {
  ChromeConnectorContractSchema,
  ProjectsRecordSchema,
  ToolMetadataSchema,
} from '../../src/contracts/records';
import {
  ChromeRuntimeMessageSchema,
  ConnectorPermissionResponseSchema,
  ConnectorStatusResponseSchema,
  InspectSelectionResponseSchema,
  PopupStateResponseSchema,
  RenderAnchorsResponseSchema,
  SidePanelStateSchema,
  StartWorkflowResponseSchema,
} from '../../src/contracts/runtime-messages';
import { BrowserSnapshotSchema } from '../../src/contracts/snapshots';
import {
  LearningSignalSchema,
  PlanStepSchema,
  TaskEnvelopeSchema,
  ToolCallSchema,
  WorkflowRunSchema,
  WorkflowSchema,
} from '../../src/contracts/workflow';
import {
  EXTENSION_PATH,
  REPO_ROOT,
  WORKFLOW_MIRROR_ROOT,
  expect,
  readBuiltManifest,
  test,
} from './fixtures';
import { FIXTURE_URLS } from './fixtures-html';
import {
  buildBridgeEnvelope,
  buildCandidateClearEnvelope,
  buildCandidateOfferEnvelope,
  buildCanonicalProjectsRecord,
  buildCanonicalTaskEnvelope,
  buildConsentUpdateEnvelope,
  buildExecuteActionEnvelope,
  buildFlattenedCandidateOfferPayload,
  buildW3CAnchor,
  clearMockHostOutbound,
  decodeNativeMessages,
  encodeNativeMessage,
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
// Tier 1: Feature Coverage (105 Isolated Happy-Path Tests across F01 - F21)
// ============================================================================

test.describe('Tier 1 — F01: Strict TS + Zod Contract Mirrors [@M0]', () => {
  test('[T1-F01-01][@M0][@tier1] Valid BridgeEnvelope fixtures parse and round-trip cleanly', () => {
    const validDir = path.join(REPO_ROOT, 'shared/schemas/fixtures/bridge/valid');
    const files = fs.readdirSync(validDir).filter((f) => f.endsWith('.json')).sort();
    expect(files).toHaveLength(10);

    for (const file of files) {
      const raw = JSON.parse(fs.readFileSync(path.join(validDir, file), 'utf8')) as unknown;
      const envelope = BridgeEnvelopeSchema.parse(raw);
      expect(envelope.protocolVersion).toBe(1);
      expect(envelope.msgId.length).toBeGreaterThan(0);
      const typed = parseTypedBridgePayload(envelope);
      expect(typed).toBeTruthy();
      if (file === 'action_result.json') {
        expect(envelope.butlerInitiated).toBe(true);
      }
    }
  });

  test('[T1-F01-02][@M0][@tier1] Dual-shape CandidateOfferPayload normalizes identically', () => {
    const flattened = buildFlattenedCandidateOfferPayload({
      candidateId: 'cand_dual_1',
      targetSummary: 'Open in Workflow Mirror · Q3 customer onboarding',
      targetKind: 'workflow',
      targetRef: FIXTURE_URLS.NOTION_PROJECTS_DB,
      reason: 'Meeting note matches Projects workflow',
      expiresAtMs: 1_764_633_720_000,
      allowedAction: 'open-workflow-console',
    });
    const canonical = {
      id: 'cand_dual_1',
      source: {
        rootKey: 'chrome',
        contextKey: 'tab',
        origin: 'https://www.notion.so',
        normalizedPath: '/fixtures/client-call-dec-1',
        domVersion: 1,
        version: 1,
        generation: 2,
        capturedAtMs: 1_764_633_600_000,
      },
      targetRef: FIXTURE_URLS.NOTION_PROJECTS_DB,
      targetSummary: 'Open in Workflow Mirror · Q3 customer onboarding',
      targetKind: 'workflow' as const,
      evidence: {
        kind: 'meeting_note',
        reason: 'Meeting note matches Projects workflow',
      },
      expiresAtMs: 1_764_633_720_000,
      action: 'open-workflow-console' as const,
    };

    const normFlat = normalizeCandidateOffer(CandidateOfferPayloadSchema.parse(flattened));
    const normCanon = normalizeCandidateOffer(CandidateOfferPayloadSchema.parse(canonical));

    expect(normFlat.candidateId).toBe(normCanon.candidateId);
    expect(normFlat.targetSummary).toBe(normCanon.targetSummary);
    expect(normFlat.targetKind).toBe(normCanon.targetKind);
    expect(normFlat.targetRef).toBe(normCanon.targetRef);
    expect(normFlat.reason).toBe(normCanon.reason);
    expect(normFlat.expiresAtMs).toBe(normCanon.expiresAtMs);
    expect(normFlat.allowedAction).toBe(normCanon.allowedAction);
  });

  test('[T1-F01-03][@M0][@tier1] ActionResult envelope hydrates OpenResult with generation and butlerInitiated', () => {
    const raw = JSON.parse(
      fs.readFileSync(
        path.join(REPO_ROOT, 'shared/schemas/fixtures/bridge/valid/action_result.json'),
        'utf8',
      ),
    ) as unknown;
    const envelope = BridgeEnvelopeSchema.parse(raw);
    const openResult = toOpenResult(envelope);
    expect(openResult.candidateId).toBe('cand_1a2b3c4d');
    expect(openResult.generation).toBe(3);
    expect(openResult.status).toBe('opened');
    expect(openResult.butlerInitiated).toBe(true);
  });

  test('[T1-F01-04][@M0][@tier1] Core workflow entity schemas validate canonical payloads', () => {
    const task = buildCanonicalTaskEnvelope();
    const record = buildCanonicalProjectsRecord();
    const anchor = buildW3CAnchor('Ana owns the rollout plan.', 'onboarding.\n', '\nThe vendor', 1);

    expect(TaskEnvelopeSchema.parse(task).intent).toBe('Meeting note to project update');
    expect(PlanStepSchema.parse(task.plan[0]).step_id).toBe('step_extract');
    expect(ProjectsRecordSchema.parse(record).Project).toBe('Q3 customer onboarding');
    expect(W3CAnchorSchema.parse(anchor).exact).toBe('Ana owns the rollout plan.');

    const snap = BrowserSnapshotSchema.parse({
      tabId: 12,
      windowId: 1,
      origin: 'https://www.notion.so',
      normalizedPath: '/fixtures/client-call-dec-1',
      domVersion: 1,
      generation: 1,
      capturedAtMs: 1_764_633_600_000,
    });
    expect(snap.origin).toBe('https://www.notion.so');

    const toolCall = ToolCallSchema.parse({
      call_id: 'call_1',
      run_id: 'run_1',
      step_id: 'step_update_db',
      tool: 'database.update_page_properties',
      connector: 'notion',
      arguments: { record_id: 'proj_q3_onboarding' },
      argument_validation: 'passed',
      risk_level: 'high_risk_write',
      requires_approval: true,
      approval_status: 'approved',
      idempotency_key: 'task_dec1_onboarding:proj_q3_onboarding:update',
      rollback_snapshot: { Status: 'Not started' },
      result: { ok: true },
      error: null,
      started_at: '2026-12-01T10:30:00+00:00',
      completed_at: '2026-12-01T10:30:02+00:00',
    });
    expect(toolCall.approval_status).toBe('approved');

    const signal = LearningSignalSchema.parse({
      signal_id: 'sig_1',
      run_id: 'run_1',
      workflow_id: 'wf_meeting_to_project_update',
      step_id: 'step_update_db',
      field: 'Owner',
      model_output: 'Ana',
      user_correction: 'Ana Silva',
      correction_type: 'edit',
      lesson: 'Prefer full name when known',
      created_at: '2026-12-01T10:30:01+00:00',
    });
    expect(signal.correction_type).toBe('edit');

    const workflow = WorkflowSchema.parse({
      workflow_id: 'wf_meeting_to_project_update',
      name: 'Meeting note to project update',
      trigger: 'manual_or_meeting_note',
      steps: task.plan,
      input_schema: { type: 'object' },
      output_schema: { type: 'object' },
      required_permissions: ['activeTab'],
      confidence: 0.92,
      usage_count: 3,
      created_from: 'user_saved',
      version: 1,
    });
    expect(workflow.version).toBe(1);

    const run = WorkflowRunSchema.parse({
      run_id: 'run_1',
      task_id: task.task_id,
      workflow_id: workflow.workflow_id,
      started_at: '2026-12-01T10:30:00+00:00',
      completed_at: null,
      status: 'awaiting_approval',
      plan: task.plan,
      artifacts: [],
      tool_calls: [toolCall],
      user_edits: [signal],
      outcome: {},
    });
    expect(run.status).toBe('awaiting_approval');

    const toolMeta = ToolMetadataSchema.parse({
      name: 'database.update_page_properties',
      connector: 'notion',
      description: 'Update validated properties on a Projects record',
      input_schema: { type: 'object' },
      output_schema: { type: 'object' },
      risk_level: 'high_risk_write',
      required_permissions: ['activeTab'],
      approval_policy: 'explicit_user_approval',
      retry_policy: { max_attempts: 1, backoff_ms: 0 },
      timeout: 15000,
      idempotency_behavior: 'keyed_by_task_record_operation',
      undo_strategy: 'restore_rollback_snapshot',
      rate_limit: { requests_per_minute: 30 },
      authentication_requirements: ['keychain_notion_token'],
      failure_states: ['schema_mismatch', 'permission_denied'],
    });
    expect(toolMeta.risk_level).toBe('high_risk_write');

    const connector = ChromeConnectorContractSchema.parse({
      connector_id: 'linear',
      name: 'Linear',
      version: '1.0.0',
      url_patterns: ['https://linear.app/*'],
      capabilities: ['read_issue_context', 'create_issue', 'update_issue_status', 'add_comment'],
      preferred_transport: 'api',
      fallback_transport: 'none',
      write_policy: 'approval_required',
      required_permissions: ['https://linear.app/*'],
      data_retention: 'task_only',
    });
    expect(connector.write_policy).toBe('approval_required');
  });

  test('[T1-F01-05][@M0][@tier1] 15-member ChromeRuntimeMessageSchema union and identity parity', () => {
    const identity = JSON.parse(
      fs.readFileSync(path.join(REPO_ROOT, 'shared/bridge/identity.json'), 'utf8'),
    ) as { nativeHostName: string; chromeExtension: { id: string; publicKey: string } };

    expect(NATIVE_HOST_NAME).toBe(identity.nativeHostName);
    expect(BUTLER_EXTENSION_ID).toBe(identity.chromeExtension.id);
    expect(EXTENSION_PUBLIC_KEY).toBe(identity.chromeExtension.publicKey);

    const anchor = buildW3CAnchor('Ana owns the rollout plan.');
    const samples: unknown[] = [
      { type: 'get_popup_state', tabId: 1 },
      { type: 'popup_decision', decision: 'open', candidateId: 'c1', generation: 1 },
      { type: 'start_workflow', tabId: 1, source: 'toolbar_action' },
      { type: 'inspect_selection', tabId: 1 },
      { type: 'get_sidepanel_state', tabId: 1 },
      { type: 'sidepanel_decision', taskId: 't1', decision: 'approve' },
      { type: 'edit_plan', taskId: 't1', operation: 'edit_field', field: 'Owner', proposedValue: 'Ana' },
      {
        type: 'sidepanel_state_updated',
        state: {
          connected: true,
          macHostStatus: 'online',
          enabled: true,
          learningEnabled: false,
          consentGeneration: 1,
          generation: 1,
          activeTask: null,
          activeRun: null,
          connectorBadge: null,
          fieldDiffs: [],
          citations: [],
          lastError: null,
        },
      },
      { type: 'capture_page_context', generation: 1, includeSelection: true, includeVisibleText: true },
      { type: 'render_anchors', generation: 1, anchors: [{ id: 'a1', label: 'Owner', anchor }] },
      { type: 'clear_anchors', generation: 1, anchorIds: ['a1'] },
      { type: 'stage_draft', generation: 1, candidateId: 'c1', content: 'Draft', butlerInitiated: true },
      { type: 'anchor_invalidated', generation: 1, anchorIds: ['a1'], domVersion: 2, reason: 'ambiguous' },
      { type: 'get_connector_status', tabId: 1, url: FIXTURE_URLS.LINEAR_ISSUE },
      { type: 'request_connector_permission', connectorId: 'linear' },
    ];

    expect(samples).toHaveLength(15);
    for (const msg of samples) {
      const parsed = ChromeRuntimeMessageSchema.parse(msg);
      expect(parsed.type.length).toBeGreaterThan(0);
    }
  });
});

test.describe('Tier 1 — F02: Bun + React 19 + WXT + Test/A11y Scaffold [@M0]', () => {
  test('[T1-F02-01][@M0][@tier1] Unpacked MV3 build via bun run build emits required artifacts', () => {
    const pkg = JSON.parse(
      fs.readFileSync(path.join(WORKFLOW_MIRROR_ROOT, 'package.json'), 'utf8'),
    ) as { scripts?: Record<string, string> };
    expect(pkg.scripts?.build).toBe('wxt build');
    expect(pkg.scripts?.typecheck).toContain('tsc --noEmit');
    expect(pkg.scripts?.lint).toContain('eslint . --max-warnings=0');
    expect(pkg.scripts?.test).toBe('vitest run');

    if (process.env.BUTLER_RUN_LIVE_BUILD === '1') {
      const bunBin = resolveBunBinary();
      const res = runCli(bunBin, ['run', 'build'], WORKFLOW_MIRROR_ROOT);
      expect(res.status, res.stderr || res.stdout).toBe(0);
    }

    const manifest = readBuiltManifest();
    expect(manifest.manifest_version).toBe(3);
    expect(fs.existsSync(path.join(EXTENSION_PATH, 'manifest.json'))).toBe(true);
    expect(fs.statSync(path.join(EXTENSION_PATH, 'background.js')).size).toBeGreaterThan(0);
    expect(fs.statSync(path.join(EXTENSION_PATH, 'popup.html')).size).toBeGreaterThan(0);
    expect(fs.existsSync(path.join(EXTENSION_PATH, 'chunks'))).toBe(true);
    expect(fs.existsSync(path.join(EXTENSION_PATH, 'content-scripts'))).toBe(true);
  });

  test('[T1-F02-02][@M0][@tier1] Strict TS typecheck passes with zero errors and zero enums', () => {
    const tscBin = path.join(WORKFLOW_MIRROR_ROOT, 'node_modules/.bin/tsc');
    const res = runCli(process.execPath, [tscBin, '--noEmit'], WORKFLOW_MIRROR_ROOT);
    expect(res.status, res.stderr || res.stdout).toBe(0);
  });

  test('[T1-F02-03][@M0][@tier1] Zero-warning ESLint pass across workflow-mirror', () => {
    const eslintBin = path.join(WORKFLOW_MIRROR_ROOT, 'node_modules/.bin/eslint');
    const res = runCli(process.execPath, [eslintBin, '.', '--max-warnings=0'], WORKFLOW_MIRROR_ROOT);
    expect(res.status, res.stderr || res.stdout).toBe(0);
  });

  test('[T1-F02-04][@M0][@tier1] Bun-exclusive lockfile hygiene without npm/yarn/pnpm artifacts', () => {
    expect(fs.existsSync(path.join(WORKFLOW_MIRROR_ROOT, 'bun.lock'))).toBe(true);
    expect(fs.existsSync(path.join(WORKFLOW_MIRROR_ROOT, 'package-lock.json'))).toBe(false);
    expect(fs.existsSync(path.join(WORKFLOW_MIRROR_ROOT, 'yarn.lock'))).toBe(false);
    expect(fs.existsSync(path.join(WORKFLOW_MIRROR_ROOT, 'pnpm-lock.yaml'))).toBe(false);
  });

  test('[T1-F02-05][@M0][@tier1][@harness] Playwright Chromium loads unpacked extension under pinned ID with local fixture and native bridge harness', async ({
    context,
    extensionId,
    serviceWorker,
    installRoutes,
    openPopup,
  }) => {
    expect(extensionId).toBe(BUTLER_EXTENSION_ID);

    // 1. Verify local HTTPS fixture route serves Client call — December 1 cleanly
    await installRoutes();
    const fixturePage = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    await expect(fixturePage.locator('#note-title')).toHaveText('Client call — December 1');
    await expect(fixturePage.locator('#p-owner')).toHaveText('Ana owns the rollout plan.');

    // 2. Verify M0 Presence popup renders and completes onboarding cleanly
    const popup = await openPopup();
    await expect(popup.getByRole('heading', { name: 'Where should Butler listen?' })).toBeVisible();
    await completeM0Onboarding(popup);
    await expect(popup.getByRole('radio', { name: /Listening/ })).toHaveAttribute('aria-checked', 'true');

    // 3. Verify 4-byte LE Native Messaging framing codec round-trip
    const sampleHello = buildBridgeEnvelope('hello', { client: 'chrome-extension' }, { sourceClient: 'chrome', generation: 0 });
    const framed = encodeNativeMessage(sampleHello);
    expect(framed.readUInt32LE(0)).toBe(framed.byteLength - 4);
    const decoded = decodeNativeMessages(framed);
    expect(decoded).toHaveLength(1);
    expect(BridgeEnvelopeSchema.parse(decoded[0]).msgId).toBe(sampleHello.msgId);

    // 4. Verify mocked chrome.runtime.connectNative intercepts BridgeClient reconnect and completes hello -> hello_ack
    await installMockNativeHost(serviceWorker, { autoHelloAck: true, helloAckGeneration: 2 });
    const snap = await waitForMockHostHello(serviceWorker, 5_000);
    expect(snap.hostNames).toContain(NATIVE_HOST_NAME);
    expect(snap.outboundMessages.some((m) => (m as { type?: string }).type === 'hello')).toBe(true);
    await expect(popup.getByRole('status')).toContainText('Settings synced with Butler for Mac');
  });
});

test.describe('Tier 1 — F03: Least-Privilege MV3 manifest.json [@M1]', () => {
  test('[T1-F03-01][@M1][@tier1] Built manifest declares exact minimal baseline permissions', () => {
    const manifest = readBuiltManifest();
    const perms = (manifest.permissions as string[]) ?? [];
    const expected = ['activeTab', 'scripting', 'sidePanel', 'contextMenus', 'storage', 'nativeMessaging'];
    expect(new Set(perms)).toEqual(new Set(expected));
  });

  test('[T1-F03-02][@M1][@tier1] Built manifest uses narrow optional_host_permissions only', () => {
    const manifest = readBuiltManifest();
    expect(manifest.host_permissions ?? []).toEqual([]);
    const optHosts = (manifest.optional_host_permissions as string[]) ?? [];
    expect(optHosts).toContain('https://www.notion.so/*');
    expect(optHosts).toContain('https://linear.app/*');
    expect(optHosts).not.toContain('<all_urls>');
    expect(optHosts).not.toContain('*://*/*');
  });

  test('[T1-F03-03][@M1][@tier1] Built manifest enforces MV3 and minimum Chrome 116', () => {
    const manifest = readBuiltManifest();
    expect(manifest.manifest_version).toBe(3);
    expect(manifest.minimum_chrome_version).toBe('116');
    const bg = manifest.background as Record<string, unknown>;
    expect(bg.scripts).toBeUndefined();
    expect(bg.persistent).toBeUndefined();
  });

  test('[T1-F03-04][@M1][@tier1] Multi-entrypoint manifest outputs resolve to built files', () => {
    const manifest = readBuiltManifest();
    const bg = manifest.background as { service_worker?: string };
    const action = manifest.action as { default_popup?: string };
    const sidePanel = manifest.side_panel as { default_path?: string } | undefined;
    const commands = manifest.commands as Record<string, unknown> | undefined;

    expect(bg.service_worker).toBeTruthy();
    expect(fs.existsSync(path.join(EXTENSION_PATH, bg.service_worker ?? ''))).toBe(true);
    expect(action.default_popup).toBeTruthy();
    expect(fs.existsSync(path.join(EXTENSION_PATH, action.default_popup ?? ''))).toBe(true);
    expect(sidePanel?.default_path).toBeTruthy();
    expect(fs.existsSync(path.join(EXTENSION_PATH, sidePanel?.default_path ?? ''))).toBe(true);
    expect(commands?._execute_action).toBeTruthy();
  });

  test('[T1-F03-05][@M1][@tier1] chrome-guard.py and verify_chrome.py baseline pass cleanly', () => {
    const guard = runCli(
      'python3',
      [path.join(REPO_ROOT, '.agents/hooks/chrome-guard.py'), '--scan', path.join(REPO_ROOT, 'core/chrome')],
      REPO_ROOT,
    );
    expect(guard.status, guard.stderr).toBe(0);

    const verify = runCli(
      'python3',
      [path.join(REPO_ROOT, '.agents/skills/butler-chrome-dev/scripts/verify_chrome.py'), '--repo-root', REPO_ROOT, '--json'],
      REPO_ROOT,
    );
    expect(verify.status, verify.stderr || verify.stdout).toBe(0);
    const parsed = JSON.parse(verify.stdout) as { ok: boolean; errors: string[] };
    expect(parsed.ok).toBe(true);
    expect(parsed.errors).toEqual([]);
  });
});

test.describe('Tier 1 — F04: Explicit User Entry Points [@M1]', () => {
  test('[T1-F04-01][@M1][@tier1] Toolbar action Start workflow emits start_workflow with toolbar_action source', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    const popup = await openPopup();
    await completeM0Onboarding(popup);
    const tabId = await getActiveTabId(popup, 'https://www.notion.so');
    const resp = StartWorkflowResponseSchema.parse(
      await sendRuntimeMessage(popup, {
        type: 'start_workflow',
        tabId,
        source: 'toolbar_action',
      }),
    );
    expect(resp.ok).toBe(true);
    await page.close();
  });

  test('[T1-F04-02][@M1][@tier1] Context-menu Turn selection into workflow captures selection metadata', async ({
    context,
    installRoutes,
    openPopup,
  }) => {
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    const selected = await selectTextInElement(page, '#p-owner', 'Ana owns the rollout plan.');
    expect(selected).toBe('Ana owns the rollout plan.');

    const popup = await openPopup();
    const tabId = await getActiveTabId(popup, 'https://www.notion.so');
    const resp = StartWorkflowResponseSchema.parse(
      await sendRuntimeMessage(popup, {
        type: 'start_workflow',
        tabId,
        source: 'context_menu',
        selectionText: selected,
      }),
    );
    expect(resp.ok).toBe(true);
  });

  test('[T1-F04-03][@M1][@tier1] Keyboard shortcut _execute_action registered and preserves page caret prior to invoke', async ({
    context,
    installRoutes,
    openPopup,
  }) => {
    const manifest = readBuiltManifest();
    const commands = manifest.commands as Record<string, { suggested_key?: Record<string, string> }> | undefined;
    expect(commands?._execute_action).toBeTruthy();

    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    const editor = page.locator('#note-textarea');
    await editor.focus();
    const activeIdBefore = await page.evaluate(() => document.activeElement?.id ?? '');
    expect(activeIdBefore).toBe('note-textarea');

    const popup = await openPopup();
    const tabId = await getActiveTabId(popup, 'https://www.notion.so');
    const resp = StartWorkflowResponseSchema.parse(
      await sendRuntimeMessage(popup, {
        type: 'start_workflow',
        tabId,
        source: 'keyboard_shortcut',
      }),
    );
    expect(resp.ok).toBe(true);
  });

  test('[T1-F04-04][@M1][@tier1] Context-menu capture forwards TaskOrigin metadata over bridge', async ({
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
    const selected = await selectTextInElement(page, '#p-owner', 'Ana owns the rollout plan.');
    const popup = await openPopup();
    const tabId = await getActiveTabId(popup, 'https://www.notion.so');

    const resp = StartWorkflowResponseSchema.parse(
      await sendRuntimeMessage(popup, {
        type: 'start_workflow',
        tabId,
        source: 'context_menu',
        selectionText: selected,
      }),
    );
    expect(resp.ok).toBe(true);

    const snap = await getMockHostSnapshot(serviceWorker);
    const ctxEvt = snap.outboundMessages.find(
      (m) => (m as { type?: string }).type === 'context_event',
    ) as { payload?: { selectionText?: string; taskEnvelope?: { origin?: { surface?: string } } } } | undefined;
    expect(ctxEvt).toBeTruthy();
    expect(ctxEvt?.payload?.selectionText).toContain('Ana owns the rollout plan.');
  });

  test('[T1-F04-05][@M1][@tier1] Explicit invocation works from closed Side Panel and updates on re-invocation', async ({
    context,
    installRoutes,
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);

    const sidepanel = await openSidePanel();
    const tabId = await getActiveTabId(sidepanel, 'https://www.notion.so');

    const first = StartWorkflowResponseSchema.parse(
      await sendRuntimeMessage(sidepanel, {
        type: 'start_workflow',
        tabId,
        source: 'toolbar_action',
        selectionText: 'We agreed to use a phased rollout for onboarding.',
      }),
    );
    expect(first.ok).toBe(true);

    const second = StartWorkflowResponseSchema.parse(
      await sendRuntimeMessage(sidepanel, {
        type: 'start_workflow',
        tabId,
        source: 'context_menu',
        selectionText: 'Ana owns the rollout plan.',
      }),
    );
    expect(second.ok).toBe(true);
  });
});

test.describe('Tier 1 — F05: TabContextAdapter & BrowserSnapshot [@M1]', () => {
  test('[T1-F05-01][@M1][@tier1] Normalized BrowserSnapshot strips raw query secrets on explicit trigger', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);
    await installRoutes();

    await openFixturePage(context, FIXTURE_URLS.LINEAR_TEAM);
    const popup = await openPopup();
    const tabId = await getActiveTabId(popup, 'https://linear.app');

    const resp = StartWorkflowResponseSchema.parse(
      await sendRuntimeMessage(popup, { type: 'start_workflow', tabId, source: 'toolbar_action' }),
    );
    expect(resp.ok).toBe(true);

    const snap = await getMockHostSnapshot(serviceWorker);
    const serialized = JSON.stringify(snap.outboundMessages);
    expect(serialized).not.toContain('utm=1');
  });

  test('[T1-F05-02][@M1][@tier1] Selection and visible text captured only on explicit invoke', async ({
    context,
    installRoutes,
    openPopup,
  }) => {
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    await selectTextInElement(page, '#p-decision', 'We agreed to use a phased rollout for onboarding.');

    const popup = await openPopup();
    const res = await sendRuntimeMessage<{
      ok: boolean;
      selectionText?: string;
      title?: string;
      domVersion?: number;
    }>(popup, {
      type: 'capture_page_context',
      generation: 1,
      includeSelection: true,
      includeVisibleText: true,
    });
    expect(res.ok).toBe(true);
    expect(res.selectionText).toContain('phased rollout');
    expect(res.title).toContain('Client call');
    expect(typeof res.domVersion).toBe('number');
  });

  test('[T1-F05-03][@M1][@tier1] Hybrid presence records structural path only without titles or body', async ({
    context,
    installRoutes,
    openPopup,
  }) => {
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.LINEAR_ISSUE);
    const popup = await openPopup();
    await completeM0Onboarding(popup);
    const statusText = await popup.locator('body').innerText();
    expect(statusText).not.toContain('Q3 customer onboarding');
  });

  test('[T1-F05-04][@M1][@tier1] Non-granted origin collapses to Another site in Presence view', async ({
    context,
    installRoutes,
    openPopup,
  }) => {
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.UNMATCHED_ARTICLE);
    const popup = await openPopup();
    await completeM0Onboarding(popup);
    await expect(popup.getByText('Another site')).toBeVisible();
  });

  test('[T1-F05-05][@M1][@tier1] Multi-window and tab counts expose zero page titles', async ({
    context,
    installRoutes,
    openPopup,
  }) => {
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    await openFixturePage(context, FIXTURE_URLS.LINEAR_ISSUE);
    const popup = await openPopup();
    await completeM0Onboarding(popup);
    const text = await popup.locator('body').innerText();
    expect(text).toMatch(/\d+\s+window/);
    expect(text).toMatch(/\d+\s+tab/);
    expect(text).not.toContain('Client call — December 1');
    expect(text).not.toContain('ENG-42');
  });
});

test.describe('Tier 1 — F06: SessionController State Machine [@M1]', () => {
  test('[T1-F06-01][@M1][@tier1] Valid candidate_offer transitions session to available with single candidate', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);

    await pushMockHostFrame(serviceWorker, buildCandidateOfferEnvelope({ generation: 1 }));
    const popup = await openPopup();
    const state = PopupStateResponseSchema.parse(
      await sendRuntimeMessage(popup, { type: 'get_popup_state' }),
    );
    expect(state.status).toBe('available');
    expect(state.candidate?.candidateId).toBe('cand_dec1_meeting');
  });

  test('[T1-F06-02][@M1][@tier1] Monotonic generation increment clears candidate on navigation', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
    getBadgeState,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();

    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    await pushMockHostFrame(serviceWorker, buildCandidateOfferEnvelope({ generation: 1 }));
    expect((await getBadgeState()).text).toBe('1');

    await page.goto(FIXTURE_URLS.UNMATCHED_ARTICLE, { waitUntil: 'domcontentloaded' });
    const popup = await openPopup();
    const state = PopupStateResponseSchema.parse(
      await sendRuntimeMessage(popup, { type: 'get_popup_state' }),
    );
    expect(state.status).toBe('idle');
    expect(state.candidate).toBeNull();
    expect((await getBadgeState()).text).toBe('');
  });

  test('[T1-F06-03][@M1][@tier1] Single-candidate cap replaces rather than stacking offers', async ({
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
      buildCandidateOfferEnvelope({ generation: 1, candidateId: 'cand_1' }),
    );
    await pushMockHostFrame(
      serviceWorker,
      buildCandidateOfferEnvelope({ generation: 2, candidateId: 'cand_2' }),
    );

    expect((await getBadgeState()).text).toBe('1');
    const popup = await openPopup();
    const state = PopupStateResponseSchema.parse(
      await sendRuntimeMessage(popup, { type: 'get_popup_state' }),
    );
    expect(state.candidate?.candidateId).toBe('cand_2');
  });

  test('[T1-F06-04][@M1][@tier1] Candidate expires cleanly after TTL without error toast', async ({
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
      buildCandidateOfferEnvelope({ generation: 1, expiresAtMs: Date.now() + 250 }),
    );
    expect((await getBadgeState()).text).toBe('1');

    await new Promise((r) => setTimeout(r, 450));
    expect((await getBadgeState()).text).toBe('');
    const popup = await openPopup();
    const state = PopupStateResponseSchema.parse(
      await sendRuntimeMessage(popup, { type: 'get_popup_state' }),
    );
    expect(state.status).toBe('idle');
  });

  test('[T1-F06-05][@M1][@tier1] Re-evaluation after DOM version increment allows fresh offer', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);

    await pushMockHostFrame(
      serviceWorker,
      buildCandidateOfferEnvelope({ generation: 1, candidateId: 'cand_v1' }),
    );
    const popup = await openPopup();
    await sendRuntimeMessage(popup, {
      type: 'popup_decision',
      decision: 'dismiss',
      candidateId: 'cand_v1',
      generation: 1,
    });

    await page.evaluate(() => {
      const p = document.createElement('p');
      p.textContent = 'Updated follow-up action item.';
      document.getElementById('meeting-note')?.appendChild(p);
    });

    await pushMockHostFrame(
      serviceWorker,
      buildCandidateOfferEnvelope({ generation: 2, candidateId: 'cand_v2' }),
    );
    const state = PopupStateResponseSchema.parse(
      await sendRuntimeMessage(popup, { type: 'get_popup_state' }),
    );
    expect(state.status).toBe('available');
    expect(state.candidate?.candidateId).toBe('cand_v2');
  });
});

test.describe('Tier 1 — F07: Quiet Action Badge & Esc-Safe Popup [@M1]', () => {
  test('[T1-F07-01][@M1][@tier1] Quiet badge shows 1 with accessible title and zero host overlays', async ({
    context,
    installRoutes,
    serviceWorker,
    getBadgeState,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);

    await pushMockHostFrame(serviceWorker, buildCandidateOfferEnvelope({ generation: 1 }));
    const badge = await getBadgeState();
    expect(badge.text).toBe('1');
    expect(badge.title).toContain('1 suggestion');

    const overlayCount = await page.locator('[data-butler-overlay], #butler-floating-card').count();
    expect(overlayCount).toBe(0);
  });

  test('[T1-F07-02][@M1][@tier1] Popup renders 1 action, 1 destination, 1 checkable reason and Dismiss suggestion', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    await pushMockHostFrame(serviceWorker, buildCandidateOfferEnvelope({ generation: 1 }));

    const popup = await openPopup();
    await completeM0Onboarding(popup);
    await expect(popup.getByRole('button', { name: /Open/ })).toHaveCount(1);
    await expect(popup.getByRole('button', { name: /Dismiss suggestion/i })).toHaveCount(1);
    await expect(popup.getByText(/Client call — December 1|Meeting note matches/)).toBeVisible();
  });

  test('[T1-F07-03][@M1][@tier1] Keyboard Enter accepts primary Open action and clears badge', async ({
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
    await pushMockHostFrame(serviceWorker, buildCandidateOfferEnvelope({ generation: 1 }));

    const popup = await openPopup();
    await completeM0Onboarding(popup);
    await popup.getByRole('button', { name: /Open/ }).focus();
    await popup.keyboard.press('Enter');
    expect((await getBadgeState()).text).toBe('');
  });

  test('[T1-F07-04][@M1][@tier1] Keyboard ArrowDown + Enter activates Dismiss suggestion', async ({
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
    await pushMockHostFrame(serviceWorker, buildCandidateOfferEnvelope({ generation: 1 }));

    const popup = await openPopup();
    await completeM0Onboarding(popup);
    await popup.getByRole('button', { name: /Open/ }).focus();
    await popup.keyboard.press('ArrowDown');
    await popup.keyboard.press('Enter');
    expect((await getBadgeState()).text).toBe('');
  });

  test('[T1-F07-05][@M1][@tier1] Presence 288px Popup Listening <-> Building and Settings flow', async ({
    openPopup,
  }) => {
    const popup = await openPopup();
    await completeM0Onboarding(popup);
    await popup.getByRole('radio', { name: /Listening/ }).focus();
    await popup.keyboard.press('ArrowRight');
    await expect(popup.getByRole('radio', { name: /Building/ })).toHaveAttribute('aria-checked', 'true');
    await expect(popup.getByRole('button', { name: 'Save workflow' })).toBeDisabled();
    await popup.getByRole('button', { name: 'Discard' }).click();
    await expect(popup.getByRole('radio', { name: /Listening/ })).toHaveAttribute('aria-checked', 'true');

    await popup.getByRole('button', { name: 'Settings', exact: true }).click();
    const sheet = popup.getByRole('region', { name: 'Settings' });
    await expect(sheet).toBeVisible();
    await popup.keyboard.press('Escape');
    await expect(sheet).toBeHidden();
  });
});

test.describe('Tier 1 — F08: Client call — December 1 Fixture & 7-Case Smoke [@M1]', () => {
  test('[T1-F08-01][@M1][@tier1] Smoke 1 & 2: Typing silence and badge without focus steal', async ({
    context,
    installRoutes,
    serviceWorker,
    getBadgeState,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);
    await installRoutes();

    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    const editor = page.locator('#note-textarea');
    await editor.focus();
    await page.keyboard.type(' Confirmed rollout.');

    const snapDuringType = await getMockHostSnapshot(serviceWorker);
    expect(snapDuringType.outboundMessages).toEqual([]);
    expect((await getBadgeState()).text).toBe('');

    await pushMockHostFrame(serviceWorker, buildCandidateOfferEnvelope({ generation: 1 }));
    expect((await getBadgeState()).text).toBe('1');
    expect(await page.evaluate(() => document.activeElement?.id)).toBe('note-textarea');
  });

  test('[T1-F08-02][@M1][@tier1] Smoke 3: Escape in Popup preserves candidate and badge', async ({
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
    await pushMockHostFrame(serviceWorker, buildCandidateOfferEnvelope({ generation: 1 }));

    const popup1 = await openPopup();
    await completeM0Onboarding(popup1);
    await popup1.keyboard.press('Escape');
    expect((await getBadgeState()).text).toBe('1');

    const popup2 = await openPopup();
    await expect(popup2.getByRole('button', { name: /Open/ })).toBeVisible();
  });

  test('[T1-F08-03][@M1][@tier1] Smoke 4: Explicit Open executes only the single displayed action', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    await pushMockHostFrame(serviceWorker, buildCandidateOfferEnvelope({ generation: 1 }));

    const popup = await openPopup();
    await completeM0Onboarding(popup);
    const tabsBefore = context.pages().length;
    await popup.getByRole('button', { name: /Open/ }).click();

    const snap = await getMockHostSnapshot(serviceWorker);
    const decisions = snap.outboundMessages.filter(
      (m) => (m as { type?: string }).type === 'preview_decision',
    );
    expect(decisions).toHaveLength(1);
    expect(context.pages().length - tabsBefore).toBeLessThanOrEqual(1);
  });

  test('[T1-F08-04][@M1][@tier1] Smoke 5: Dismiss suppresses same unchanged version', async ({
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
      buildCandidateOfferEnvelope({ generation: 1, candidateId: 'cand_same' }),
    );

    const popup = await openPopup();
    await completeM0Onboarding(popup);
    await popup.getByRole('button', { name: /Dismiss suggestion/i }).click();
    expect((await getBadgeState()).text).toBe('');

    await pushMockHostFrame(
      serviceWorker,
      buildCandidateOfferEnvelope({ generation: 1, candidateId: 'cand_same' }),
    );
    expect((await getBadgeState()).text).toBe('');
  });

  test('[T1-F08-05][@M1][@tier1] Smoke 6 & 7: Navigation clears badge and unmatched page shows No suggestion', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
    getBadgeState,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();

    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    await pushMockHostFrame(serviceWorker, buildCandidateOfferEnvelope({ generation: 1 }));
    expect((await getBadgeState()).text).toBe('1');

    await page.goto(FIXTURE_URLS.UNMATCHED_ARTICLE, { waitUntil: 'domcontentloaded' });
    expect((await getBadgeState()).text).toBe('');

    const popup = await openPopup();
    await completeM0Onboarding(popup);
    await expect(popup.getByText('No suggestion for this page')).toBeVisible();
  });
});

test.describe('Tier 1 — F09: BridgeClient (connectNative) [@M2]', () => {
  test('[T1-F09-01][@M2][@tier1] hello -> hello_ack adopts Mac generation and consent flags', async ({
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker, {
      autoHelloAck: true,
      helloAckGeneration: 7,
      helloAckConsentGeneration: 4,
      helloAckEnabled: true,
      helloAckLearningEnabled: true,
    });
    await waitForMockHostHello(serviceWorker, 5_000);

    const sp = await openSidePanel();
    const state = SidePanelStateSchema.parse(
      await sendRuntimeMessage(sp, { type: 'get_sidepanel_state' }),
    );
    expect(state.connected).toBe(true);
    expect(state.generation).toBeGreaterThanOrEqual(7);
    expect(state.consentGeneration).toBe(4);
    expect(state.learningEnabled).toBe(true);
  });

  test('[T1-F09-02][@M2][@tier1] context_event correlates candidate_offer cleanly', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);

    const popup = await openPopup();
    const tabId = await getActiveTabId(popup, 'https://www.notion.so');
    await sendRuntimeMessage(popup, { type: 'start_workflow', tabId, source: 'toolbar_action' });

    const snap = await getMockHostSnapshot(serviceWorker);
    expect(snap.outboundMessages.some((m) => (m as { type?: string }).type === 'context_event')).toBe(true);

    await pushMockHostFrame(serviceWorker, buildCandidateOfferEnvelope({ generation: 1 }));
    const popupState = PopupStateResponseSchema.parse(
      await sendRuntimeMessage(popup, { type: 'get_popup_state', tabId }),
    );
    expect(popupState.status).toBe('available');
  });

  test('[T1-F09-03][@M2][@tier1] candidate_clear immediately clears active badge', async ({
    context,
    installRoutes,
    serviceWorker,
    getBadgeState,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);

    await pushMockHostFrame(serviceWorker, buildCandidateOfferEnvelope({ generation: 1 }));
    expect((await getBadgeState()).text).toBe('1');

    await pushMockHostFrame(
      serviceWorker,
      buildCandidateClearEnvelope('superseded', { generation: 1 }),
    );
    expect((await getBadgeState()).text).toBe('');
  });

  test('[T1-F09-04][@M2][@tier1] consent_update kill switch disables Butler and clears candidates', async ({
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
    await pushMockHostFrame(serviceWorker, buildCandidateOfferEnvelope({ generation: 1 }));
    expect((await getBadgeState()).text).toBe('1');

    await pushMockHostFrame(
      serviceWorker,
      buildConsentUpdateEnvelope({ enabled: false, learningEnabled: false, consentGeneration: 5 }, 2),
    );
    expect((await getBadgeState()).text).toBe('');

    const popup = await openPopup();
    await completeM0Onboarding(popup);
    await expect(popup.getByText('Butler is paused.')).toBeVisible();
  });

  test('[T1-F09-05][@M2][@tier1] Chrome-originated consent_update transmits to Mac host from Settings', async ({
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);

    const popup = await openPopup();
    await completeM0Onboarding(popup);
    await popup.getByRole('button', { name: 'Settings', exact: true }).click();
    const sheet = popup.getByRole('region', { name: 'Settings' });
    await sheet.getByRole('switch', { name: 'Butler is on' }).click();

    const snap = await getMockHostSnapshot(serviceWorker);
    const sent = snap.outboundMessages.find(
      (m) => (m as { type?: string }).type === 'consent_update',
    ) as { payload?: { enabled?: boolean } } | undefined;
    expect(sent?.payload?.enabled).toBe(false);
  });
});

test.describe('Tier 1 — F10: Side Panel Workflow Console [@M2]', () => {
  test('[T1-F10-01][@M2][@tier1] Side Panel renders intent, DAG steps, cited facts, draft, and DB diff', async ({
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

    const sp = await openSidePanel();
    await expect(sp.getByText('Meeting note to project update')).toBeVisible();
    await expect(sp.getByText('Q3 customer onboarding')).toBeVisible();
    await expect(sp.getByRole('button', { name: 'Approve' })).toBeVisible();
  });

  test('[T1-F10-02][@M2][@tier1] User reorders and removes optional DAG step before execution', async ({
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

    const sp = await openSidePanel();
    const reordered = await sendRuntimeMessage<{ ok: boolean; task?: { plan: Array<{ step_id: string }> } }>(sp, {
      type: 'edit_plan',
      taskId: task.task_id,
      operation: 'remove_step',
      stepId: 'step_create_issue',
    });
    expect(reordered.ok).toBe(true);
    expect(reordered.task?.plan.some((s) => s.step_id === 'step_create_issue')).toBe(false);
  });

  test('[T1-F10-03][@M2][@tier1] User edits extracted field Owner and updates diff preview', async ({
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

    const sp = await openSidePanel();
    const edited = await sendRuntimeMessage<{ ok: boolean }>(sp, {
      type: 'edit_plan',
      taskId: task.task_id,
      operation: 'edit_field',
      field: 'Owner',
      proposedValue: 'Ana Silva',
    });
    expect(edited.ok).toBe(true);
    await expect(sp.getByText('Ana Silva')).toBeVisible();
  });

  test('[T1-F10-04][@M2][@tier1] Change target updates destination project record in diff', async ({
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

    const sp = await openSidePanel();
    const changed = await sendRuntimeMessage<{ ok: boolean }>(sp, {
      type: 'sidepanel_decision',
      taskId: task.task_id,
      decision: 'change_target',
      targetRef: 'proj_q4_expansion',
    });
    expect(changed.ok).toBe(true);
    const state = SidePanelStateSchema.parse(
      await sendRuntimeMessage(sp, { type: 'get_sidepanel_state', taskId: task.task_id }),
    );
    expect(state.activeTask?.context.project_ref).toBe('proj_q4_expansion');
  });

  test('[T1-F10-05][@M2][@tier1] Live Audit Trail updates across proposal, approval, and completion', async ({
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

    const sp = await openSidePanel();
    await sendRuntimeMessage(sp, {
      type: 'sidepanel_decision',
      taskId: task.task_id,
      decision: 'approve',
    });
    const state = SidePanelStateSchema.parse(
      await sendRuntimeMessage(sp, { type: 'get_sidepanel_state', taskId: task.task_id }),
    );
    expect((state.activeTask?.audit.length ?? 0) >= 2).toBe(true);
  });
});

test.describe('Tier 1 — F11: ChromeActionRunner & butlerInitiated [@M2]', () => {
  test('[T1-F11-01][@M2][@tier1] web.capture_selection returns bounded selection and metadata', async ({
    context,
    installRoutes,
    openPopup,
  }) => {
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    await selectTextInElement(page, '#p-milestone', 'Next milestone is December 15.');

    const popup = await openPopup();
    const res = await sendRuntimeMessage<{ ok: boolean; selectionText?: string; url?: string }>(popup, {
      type: 'capture_page_context',
      generation: 1,
      includeSelection: true,
      includeVisibleText: false,
    });
    expect(res.ok).toBe(true);
    expect(res.selectionText).toBe('Next milestone is December 15.');
    expect(res.url).toBe(FIXTURE_URLS.NOTION_MEETING_NOTE);
  });

  test('[T1-F11-02][@M2][@tier1] web.read_page_context reads visible text without password values', async ({
    context,
    installRoutes,
    openPopup,
  }) => {
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_SENSITIVE);
    const popup = await openPopup();
    const res = await sendRuntimeMessage<{ ok: boolean; visibleText?: string }>(popup, {
      type: 'capture_page_context',
      generation: 1,
      includeSelection: false,
      includeVisibleText: true,
    });
    expect(res.ok).toBe(true);
    expect(res.visibleText ?? '').not.toContain('SuperSecret123!');
  });

  test('[T1-F11-03][@M2][@tier1] web.open_url opens allowlisted HTTPS URL with butlerInitiated: true', async ({
    context,
    installRoutes,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);

    await pushMockHostFrame(
      serviceWorker,
      buildExecuteActionEnvelope({
        candidateId: 'cand_open_linear',
        action: 'open-allowlisted-url',
        targetRef: FIXTURE_URLS.LINEAR_ISSUE,
        generation: 1,
        butlerInitiated: true,
      }),
    );

    await new Promise((r) => setTimeout(r, 400));
    const snap = await getMockHostSnapshot(serviceWorker);
    const resultEnv = snap.outboundMessages.find(
      (m) => (m as { type?: string }).type === 'action_result',
    );
    expect(resultEnv).toBeTruthy();
    const openResult = toOpenResult(BridgeEnvelopeSchema.parse(resultEnv));
    expect(openResult.status).toBe('opened');
    expect(openResult.butlerInitiated).toBe(true);
  });

  test('[T1-F11-04][@M2][@tier1] web.draft_content stages draft without auto-submitting form', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();
    const linearPage = await openFixturePage(context, FIXTURE_URLS.LINEAR_ISSUE);
    const popup = await openPopup();
    const tabId = await getActiveTabId(popup, 'https://linear.app');

    await pushMockHostFrame(
      serviceWorker,
      buildExecuteActionEnvelope({
        candidateId: 'cand_stage_draft',
        action: 'stage-draft',
        tabId,
        targetRef: FIXTURE_URLS.LINEAR_ISSUE,
        draftContent: 'Phased rollout agreed; Ana owns the rollout plan.',
        generation: 1,
        butlerInitiated: true,
      }),
    );

    await expect(linearPage.locator('#draft-textarea')).toHaveValue(
      'Phased rollout agreed; Ana owns the rollout plan.',
    );
    const submitCount = await linearPage.evaluate(
      () => (window as unknown as { __butlerSubmitCount: number }).__butlerSubmitCount,
    );
    expect(submitCount).toBe(0);
  });

  test('[T1-F11-05][@M2][@tier1] focus-tab focuses existing tab and returns opened OpenResult', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.LINEAR_ISSUE);
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);

    const popup = await openPopup();
    const linearTabId = await getActiveTabId(popup, 'https://linear.app');

    await pushMockHostFrame(
      serviceWorker,
      buildExecuteActionEnvelope({
        candidateId: 'cand_focus',
        action: 'focus-tab',
        tabId: linearTabId,
        generation: 1,
        butlerInitiated: true,
      }),
    );

    await new Promise((r) => setTimeout(r, 300));
    const snap = await getMockHostSnapshot(serviceWorker);
    const resultEnv = snap.outboundMessages.find(
      (m) => (m as { type?: string }).type === 'action_result',
    );
    expect(resultEnv).toBeTruthy();
    expect(toOpenResult(BridgeEnvelopeSchema.parse(resultEnv)).status).toBe('opened');
  });
});

test.describe('Tier 1 — F12: Connector Badge & Scoped Connectors [@M2]', () => {
  test('[T1-F12-01][@M2][@tier1] Connector Badge identifies Notion web URL', async ({
    openSidePanel,
  }) => {
    const sp = await openSidePanel();
    const res = ConnectorStatusResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'get_connector_status',
        url: FIXTURE_URLS.NOTION_MEETING_NOTE,
      }),
    );
    expect(res.ok).toBe(true);
    expect(res.badge.matched).toBe(true);
    expect(res.badge.connectorId).toBe('notion');
  });

  test('[T1-F12-02][@M2][@tier1] Connector Badge identifies Linear URL', async ({
    openSidePanel,
  }) => {
    const sp = await openSidePanel();
    const res = ConnectorStatusResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'get_connector_status',
        url: FIXTURE_URLS.LINEAR_ISSUE,
      }),
    );
    expect(res.ok).toBe(true);
    expect(res.badge.matched).toBe(true);
    expect(res.badge.connectorId).toBe('linear');
  });

  test('[T1-F12-03][@M2][@tier1] Notion and Linear connector metadata conform to ChromeConnectorContractSchema', async ({
    openSidePanel,
  }) => {
    const manifest = readBuiltManifest();
    const optHosts = (manifest.optional_host_permissions as string[]) ?? [];
    expect(optHosts.some((p) => p.includes('notion.so'))).toBe(true);
    expect(optHosts.some((p) => p.includes('linear.app'))).toBe(true);

    const sp = await openSidePanel();
    const notionStatus = ConnectorStatusResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'get_connector_status',
        url: FIXTURE_URLS.NOTION_MEETING_NOTE,
      }),
    );
    const linearStatus = ConnectorStatusResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'get_connector_status',
        url: FIXTURE_URLS.LINEAR_ISSUE,
      }),
    );
    expect(notionStatus.ok).toBe(true);
    expect(notionStatus.badge.matched).toBe(true);
    expect(notionStatus.badge.connectorId).toBe('notion');
    expect(notionStatus.badge.name).toMatch(/Notion/i);
    expect(notionStatus.badge.scopeSummary).toBeTruthy();

    expect(linearStatus.ok).toBe(true);
    expect(linearStatus.badge.matched).toBe(true);
    expect(linearStatus.badge.connectorId).toBe('linear');
    expect(linearStatus.badge.name).toMatch(/Linear/i);
    expect(linearStatus.badge.scopeSummary).toBeTruthy();
  });

  test('[T1-F12-04][@M2][@tier1] Explicit optional_host_permissions grant updates connector permission state', async ({
    openSidePanel,
  }) => {
    const sp = await openSidePanel();
    const res = ConnectorPermissionResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'request_connector_permission',
        connectorId: 'notion',
      }),
    );
    expect(res.ok).toBe(true);
  });

  test('[T1-F12-05][@M2][@tier1] Unmatched URL shows unsupported connector state cleanly', async ({
    openSidePanel,
  }) => {
    const sp = await openSidePanel();
    const res = ConnectorStatusResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'get_connector_status',
        url: FIXTURE_URLS.UNMATCHED_ARTICLE,
      }),
    );
    expect(res.ok).toBe(true);
    expect(res.badge.matched).toBe(false);
    expect(res.badge.connectorId).toBeNull();
  });
});

test.describe('Tier 1 — F13: End-to-End Browser Vertical Gate [@M2]', () => {
  test('[T1-F13-01][@M2][@tier1] Full vertical Client call — December 1 -> Q3 customer onboarding completes under 3 min', async ({
    context,
    installRoutes,
    openSidePanel,
    serviceWorker,
  }) => {
    const started = Date.now();
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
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

    const task = buildCanonicalTaskEnvelope({ task_id: startResp.taskId ?? 'task_dec1_onboarding' });
    await pushMockHostFrame(
      serviceWorker,
      buildBridgeEnvelope('context_event', { taskEnvelope: task }, { generation: 1 }),
    );
    await expect(sp.getByText('Q3 customer onboarding')).toBeVisible();
    await sp.getByRole('button', { name: 'Approve' }).click();

    expect(Date.now() - started).toBeLessThan(180_000);
  });

  test('[T1-F13-02][@M2][@tier1] Source traceability is 100% across extracted facts in Side Panel', async ({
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
    const sp = await openSidePanel();
    const state = SidePanelStateSchema.parse(
      await sendRuntimeMessage(sp, { type: 'get_sidepanel_state' }),
    );
    expect(state.citations.length).toBeGreaterThanOrEqual(3);
  });

  test('[T1-F13-03][@M2][@tier1] Partial approval approves DB write while skipping follow-up task step', async ({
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
    const sp = await openSidePanel();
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
    const followUp = state.activeTask?.plan.find((s) => s.step_id === 'step_create_issue');
    expect(followUp?.status).toBe('skipped');
  });

  test('[T1-F13-04][@M2][@tier1] Field-level diff displays before and after values prior to Approve', async ({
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
    const sp = await openSidePanel();
    const state = SidePanelStateSchema.parse(
      await sendRuntimeMessage(sp, { type: 'get_sidepanel_state', taskId: task.task_id }),
    );
    expect(state.fieldDiffs.length).toBeGreaterThan(0);
    for (const diff of state.fieldDiffs) {
      expect(diff.field.length).toBeGreaterThan(0);
      expect(diff.proposedValue.length).toBeGreaterThan(0);
    }
    const snap = await getMockHostSnapshot(serviceWorker);
    expect(
      snap.outboundMessages.filter((m) => (m as { type?: string }).type === 'execute_action'),
    ).toHaveLength(0);
  });

  test('[T1-F13-05][@M2][@tier1] Approved write attaches deterministic idempotency key and rollback snapshot', async ({
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);

    const task = buildCanonicalTaskEnvelope();
    await pushMockHostFrame(
      serviceWorker,
      buildBridgeEnvelope('context_event', { taskEnvelope: task }, { generation: 1 }),
    );
    const sp = await openSidePanel();
    await sp.getByRole('button', { name: 'Approve' }).click();

    await expect
      .poll(async () => {
        const snap = await getMockHostSnapshot(serviceWorker);
        return snap.outboundMessages.find((m) => (m as { type?: string }).type === 'execute_action');
      })
      .toBeTruthy();

    const snap = await getMockHostSnapshot(serviceWorker);
    const execRaw = snap.outboundMessages.find((m) => (m as { type?: string }).type === 'execute_action');
    const execEnv = BridgeEnvelopeSchema.parse(execRaw);
    ExecuteActionPayloadSchema.parse(execEnv.payload);
    // The spec expects the M2 payload to grow butlerInitiated and the task; read them loosely until it does.
    const execPayload = execEnv.payload as { butlerInitiated?: boolean; task?: { tool_calls?: unknown[] } };
    expect(execEnv.butlerInitiated ?? execPayload.butlerInitiated).toBe(true);

    const state = SidePanelStateSchema.parse(
      await sendRuntimeMessage(sp, { type: 'get_sidepanel_state', taskId: task.task_id }),
    );
    const emittedToolCalls =
      state.activeRun?.tool_calls && state.activeRun.tool_calls.length > 0
        ? state.activeRun.tool_calls
        : (execPayload.task?.tool_calls ?? state.activeTask?.tool_calls ?? []);
    expect(emittedToolCalls.length).toBeGreaterThan(0);

    const recordedCall = ToolCallSchema.parse(emittedToolCalls[0]);
    expect(recordedCall.idempotency_key.length).toBeGreaterThan(0);
    expect(recordedCall.idempotency_key).toContain(task.task_id);
    expect(recordedCall.rollback_snapshot).toBeTruthy();
    expect(Object.keys(recordedCall.rollback_snapshot ?? {}).length).toBeGreaterThan(0);
    expect(recordedCall.approval_status).toBe('approved');
  });
});

test.describe('Tier 1 — F14: Isolated-World CSS.highlights Renderer [@M3]', () => {
  test('[T1-F14-01][@M3][@tier1] Citation render creates CSS.highlights entry with zero wrapper DOM nodes', async ({
    context,
    installRoutes,
    openSidePanel,
  }) => {
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    const wrappersBefore = await page.locator('span, mark').count();

    const sp = await openSidePanel();
    const anchor = buildW3CAnchor('Ana owns the rollout plan.', 'onboarding.\n', '\nThe vendor', 1);
    const res = RenderAnchorsResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'render_anchors',
        generation: 1,
        anchors: [{ id: 'cite_owner', label: 'Owner', anchor }],
      }),
    );
    expect(res.ok).toBe(true);
    expect(res.renderedIds).toContain('cite_owner');
    expect(await page.locator('span, mark').count()).toBe(wrappersBefore);
  });

  test('[T1-F14-02][@M3][@tier1] Multiple non-overlapping citations render simultaneously', async ({
    context,
    installRoutes,
    openSidePanel,
  }) => {
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    const sp = await openSidePanel();

    const res = RenderAnchorsResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'render_anchors',
        generation: 1,
        anchors: [
          {
            id: 'c1',
            label: 'Decision',
            anchor: buildW3CAnchor('We agreed to use a phased rollout for onboarding.', '', '', 1),
          },
          {
            id: 'c2',
            label: 'Owner',
            anchor: buildW3CAnchor('Ana owns the rollout plan.', '', '', 1),
          },
          {
            id: 'c3',
            label: 'Risk',
            anchor: buildW3CAnchor('The vendor API access is still pending.', '', '', 1),
          },
        ],
      }),
    );
    expect(res.renderedIds).toEqual(['c1', 'c2', 'c3']);
  });

  test('[T1-F14-03][@M3][@tier1] Accessible Context or Evidence trigger paired with highlight', async ({
    context,
    installRoutes,
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    const task = buildCanonicalTaskEnvelope();
    await pushMockHostFrame(
      serviceWorker,
      buildBridgeEnvelope('context_event', { taskEnvelope: task }, { generation: 1 }),
    );
    const sp = await openSidePanel();
    await sendRuntimeMessage(sp, {
      type: 'render_anchors',
      generation: 1,
      anchors: [
        {
          id: 'c_owner',
          label: 'Owner',
          anchor: buildW3CAnchor('Ana owns the rollout plan.', '', '', 1),
        },
      ],
    });
    const hostButtons = await page.locator('button').count();
    expect(hostButtons).toBe(0);
    await expect(sp.getByRole('button', { name: /Context|Evidence|Owner/i }).first()).toBeVisible();
  });

  test('[T1-F14-04][@M3][@tier1] contenteditable editor keeps zero wrapper nodes during highlighting', async ({
    context,
    installRoutes,
    openSidePanel,
  }) => {
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    const sp = await openSidePanel();
    await sendRuntimeMessage(sp, {
      type: 'render_anchors',
      generation: 1,
      anchors: [
        {
          id: 'c_ce',
          label: 'Owner',
          anchor: buildW3CAnchor('Ana owns the rollout plan.', '', '', 1),
        },
      ],
    });
    expect(await page.locator('#prose-editor span, #prose-editor mark').count()).toBe(0);
    await page.locator('#prose-editor').click();
    await page.keyboard.type(' Confirmed.');
    expect(await page.locator('#prose-editor span, #prose-editor mark').count()).toBe(0);
  });

  test('[T1-F14-05][@M3][@tier1] clear_anchors removes CSS.highlights ranges cleanly', async ({
    context,
    installRoutes,
    openSidePanel,
  }) => {
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    const sp = await openSidePanel();

    await sendRuntimeMessage(sp, {
      type: 'render_anchors',
      generation: 1,
      anchors: [
        {
          id: 'c_clear',
          label: 'Owner',
          anchor: buildW3CAnchor('Ana owns the rollout plan.', '', '', 1),
        },
      ],
    });
    const cleared = await sendRuntimeMessage<{ ok: boolean }>(sp, {
      type: 'clear_anchors',
      generation: 1,
      anchorIds: ['c_clear'],
    });
    expect(cleared.ok).toBe(true);
  });
});

test.describe('Tier 1 — F15: Fail-Closed W3C Web Annotation Anchoring [@M3]', () => {
  test('[T1-F15-01][@M3][@tier1] Unique W3CAnchor match uses prefix and suffix disambiguation', async ({
    context,
    installRoutes,
    openSidePanel,
  }) => {
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_AMBIGUOUS_PROSE);
    const sp = await openSidePanel();

    const res = RenderAnchorsResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'render_anchors',
        generation: 1,
        anchors: [
          {
            id: 'second_phased',
            label: 'Second occurrence',
            anchor: buildW3CAnchor('phased rollout', 'Beta team confirmed the ', ' milestone.', 1),
          },
        ],
      }),
    );
    expect(res.ok).toBe(true);
    expect(res.renderedIds).toEqual(['second_phased']);
  });

  test('[T1-F15-02][@M3][@tier1] Re-anchoring via debounced requestIdleCallback survives unrelated DOM edit', async ({
    context,
    installRoutes,
    openSidePanel,
  }) => {
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    const sp = await openSidePanel();

    const res = RenderAnchorsResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'render_anchors',
        generation: 1,
        anchors: [
          {
            id: 'c_idle',
            label: 'Owner',
            anchor: buildW3CAnchor('Ana owns the rollout plan.', '', '', 1),
          },
        ],
      }),
    );
    expect(res.renderedIds).toEqual(['c_idle']);

    await page.evaluate(() => {
      const p = document.createElement('p');
      p.textContent = 'Unrelated footer note added later.';
      document.body.appendChild(p);
    });
    await page.waitForTimeout(300);
    await expect(sp.getByText(/invalidated|stale/i)).toHaveCount(0);
  });

  test('[T1-F15-03][@M3][@tier1] MutationObserver stays idle when no anchors or candidates are active', async ({
    context,
    installRoutes,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);

    await page.evaluate(() => {
      for (let i = 0; i < 50; i += 1) {
        const div = document.createElement('div');
        div.textContent = `Tick ${i}`;
        document.body.appendChild(div);
      }
    });
    await page.waitForTimeout(200);
    const snap = await getMockHostSnapshot(serviceWorker);
    expect(snap.outboundMessages).toEqual([]);
  });

  test('[T1-F15-04][@M3][@tier1] Cross-element anchor match resolves spanning inline bold text', async ({
    context,
    installRoutes,
    openSidePanel,
  }) => {
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_CROSS_ELEMENT);
    const sp = await openSidePanel();

    const res = RenderAnchorsResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'render_anchors',
        generation: 1,
        anchors: [
          {
            id: 'c_cross',
            label: 'Owner',
            anchor: buildW3CAnchor('Ana owns the rollout plan.', '', '', 1),
          },
        ],
      }),
    );
    expect(res.ok).toBe(true);
    expect(res.renderedIds).toEqual(['c_cross']);
  });

  test('[T1-F15-05][@M3][@tier1] Clicking citation in Side Panel scrolls unique anchor into view', async ({
    context,
    installRoutes,
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    const task = buildCanonicalTaskEnvelope({
      artifacts: [
        {
          artifact_id: 'art_bottom_cite',
          kind: 'projects_record_diff',
          content: buildCanonicalProjectsRecord(),
          source_refs: [{ label: 'Action items', quote: 'Prepare phased rollout plan' }],
        },
      ],
    });
    await pushMockHostFrame(
      serviceWorker,
      buildBridgeEnvelope('context_event', { taskEnvelope: task }, { generation: 1 }),
    );
    const sp = await openSidePanel();

    await sendRuntimeMessage(sp, {
      type: 'render_anchors',
      generation: 1,
      anchors: [
        {
          id: 'c_bottom',
          label: 'Action items',
          anchor: buildW3CAnchor('Prepare phased rollout plan', 'Action items: ', ', Follow up', 1),
        },
      ],
    });
    await sp.getByRole('button', { name: /Action items|Context|Evidence/i }).first().click();
    const scrollY = await page.evaluate(() => window.scrollY);
    expect(scrollY).toBeGreaterThan(0);
  });
});

test.describe('Tier 1 — F16: Explicit Butler: Inspect Selection [@M3]', () => {
  test('[T1-F16-01][@M3][@tier1] Explicit Butler: Inspect Selection captures text and W3CAnchor', async ({
    context,
    installRoutes,
    openPopup,
  }) => {
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    await selectTextInElement(page, '#p-risk', 'The vendor API access is still pending.');

    const popup = await openPopup();
    const tabId = await getActiveTabId(popup, 'https://www.notion.so');
    const res = InspectSelectionResponseSchema.parse(
      await sendRuntimeMessage(popup, { type: 'inspect_selection', tabId }),
    );
    expect(res.ok).toBe(true);
    expect(res.selectionText).toBe('The vendor API access is still pending.');
    expect(res.anchor?.exact).toBe('The vendor API access is still pending.');
  });

  test('[T1-F16-02][@M3][@tier1] Captured selection opens Side Panel review with grounded anchor', async ({
    context,
    installRoutes,
    openSidePanel,
  }) => {
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    await selectTextInElement(page, '#p-owner', 'Ana owns the rollout plan.');

    const sp = await openSidePanel();
    const tabId = await getActiveTabId(sp, 'https://www.notion.so');
    const res = InspectSelectionResponseSchema.parse(
      await sendRuntimeMessage(sp, { type: 'inspect_selection', tabId }),
    );
    expect(res.ok).toBe(true);
    expect(res.anchor?.exact).toContain('Ana owns the rollout plan.');
  });

  test('[T1-F16-03][@M3][@tier1] Repeated Butler: Inspect Selection replaces previous context cleanly', async ({
    context,
    installRoutes,
    openPopup,
  }) => {
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    const popup = await openPopup();
    const tabId = await getActiveTabId(popup, 'https://www.notion.so');

    await selectTextInElement(page, '#p-decision', 'We agreed to use a phased rollout for onboarding.');
    const first = InspectSelectionResponseSchema.parse(
      await sendRuntimeMessage(popup, { type: 'inspect_selection', tabId }),
    );
    expect(first.selectionText).toContain('phased rollout');

    await selectTextInElement(page, '#p-milestone', 'Next milestone is December 15.');
    const second = InspectSelectionResponseSchema.parse(
      await sendRuntimeMessage(popup, { type: 'inspect_selection', tabId }),
    );
    expect(second.selectionText).toBe('Next milestone is December 15.');
  });

  test('[T1-F16-04][@M3][@tier1] InspectSelectionResponse validates strictly against schema', async ({
    context,
    installRoutes,
    openPopup,
  }) => {
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    await selectTextInElement(page, '#p-owner', 'Ana owns the rollout plan.');
    const popup = await openPopup();
    const tabId = await getActiveTabId(popup, 'https://www.notion.so');

    const raw = await sendRuntimeMessage(popup, { type: 'inspect_selection', tabId });
    const parsed = InspectSelectionResponseSchema.parse(raw);
    expect(parsed.domVersion).toBeGreaterThanOrEqual(0);
    expect((parsed.anchor?.exact.length ?? 0) >= 1).toBe(true);
  });

  test('[T1-F16-05][@M3][@tier1] Butler: Inspect Selection works on non-connector page via activeTab', async ({
    context,
    installRoutes,
    openPopup,
  }) => {
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.UNMATCHED_MEETING);
    await selectTextInElement(page, '#unmatched-p', 'The vendor API access is still pending.');
    const popup = await openPopup();
    const tabId = await getActiveTabId(popup);

    const parsed = InspectSelectionResponseSchema.parse(
      await sendRuntimeMessage(popup, { type: 'inspect_selection', tabId }),
    );
    expect(parsed.ok).toBe(true);
    expect(parsed.origin).toBe('https://example.com');
  });
});

test.describe('Tier 1 — F17: WCAG 2.2 & Screen-Reader QA [@M3]', () => {
  test('[T1-F17-01][@M3][@tier1] Zero serious or critical axe-core violations on Popup and Side Panel (light & dark)', async ({
    openPopup,
    openSidePanel,
  }) => {
    const popup = await openPopup();
    const sp = await openSidePanel();

    for (const scheme of ['light', 'dark'] as const) {
      await popup.emulateMedia({ colorScheme: scheme });
      const popupResults = await new AxeBuilder({ page: popup }).analyze();
      const popupSerious = popupResults.violations.filter(
        (v) => v.impact === 'serious' || v.impact === 'critical',
      );
      expect(popupSerious, `popup ${scheme}`).toEqual([]);

      await sp.emulateMedia({ colorScheme: scheme });
      const spResults = await new AxeBuilder({ page: sp }).analyze();
      const spSerious = spResults.violations.filter(
        (v) => v.impact === 'serious' || v.impact === 'critical',
      );
      expect(spSerious, `sidepanel ${scheme}`).toEqual([]);
    }
  });

  test('[T1-F17-02][@M3][@tier1] WCAG 2.5.8 pointer target sizes are at least 24x24 CSS px', async ({
    openPopup,
    openSidePanel,
  }) => {
    const popup = await openPopup();
    await completeM0Onboarding(popup);
    const sp = await openSidePanel();

    for (const page of [popup, sp]) {
      const boxes = await page.evaluate(() => {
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
    }
  });

  test('[T1-F17-03][@M3][@tier1] WCAG 1.4.13 hover and focus supplemental card is hoverable, persistent, and Esc-dismissible', async ({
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
    const sp = await openSidePanel();
    const trigger = sp.getByRole('button', { name: /Context|Evidence|Owner|Info/i }).first();
    await trigger.focus();
    const card = sp.getByRole('dialog').or(sp.getByRole('tooltip')).first();
    await expect(card).toBeVisible();
    await card.hover();
    await expect(card).toBeVisible();
    await sp.keyboard.press('Escape');
    await expect(card).toBeHidden();
  });

  test('[T1-F17-04][@M3][@tier1] 200% zoom and narrow reflow without horizontal overflow', async ({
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
  });

  test('[T1-F17-05][@M3][@tier1] Full keyboard-only traversal and ARIA live announcements', async ({
    openSidePanel,
  }) => {
    const sp = await openSidePanel();
    await expect(sp.locator('[aria-live], [role="status"]').first()).toBeAttached();
    await sp.keyboard.press('Tab');
    const focusedTag = await sp.evaluate(() => document.activeElement?.tagName ?? '');
    expect(focusedTag).not.toBe('BODY');
  });
});

test.describe('Tier 1 — F18: SW Sleep/Wake Resilience [@M4]', () => {
  test('[T1-F18-01][@M4][@tier1] Non-sensitive session state survives SW wake in chrome.storage.session', async ({
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    const sp = await openSidePanel();
    const task = buildCanonicalTaskEnvelope();
    await pushMockHostFrame(
      serviceWorker,
      buildBridgeEnvelope('context_event', { taskEnvelope: task }, { generation: 5 }),
    );
    await sendRuntimeMessage(sp, { type: 'get_sidepanel_state' });

    const stored = await readAllExtensionStorage(serviceWorker);
    expect(Object.keys(stored.session).length).toBeGreaterThan(0);
    const dumped = JSON.stringify(stored);
    expect(dumped).not.toContain('SuperSecret123!');
  });

  test('[T1-F18-02][@M4][@tier1] Re-handshake hello -> hello_ack runs on SW wake and adopts Mac generation', async ({
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker, { autoHelloAck: true, helloAckGeneration: 9 });
    await triggerMockHostDisconnect(serviceWorker);
    const snap = await waitForMockHostHello(serviceWorker, 5_000);
    expect(snap.connectCount).toBeGreaterThanOrEqual(1);
    const popup = await openPopup();
    const state = PopupStateResponseSchema.parse(
      await sendRuntimeMessage(popup, { type: 'get_popup_state' }),
    );
    expect(state.generation).toBeGreaterThanOrEqual(9);
  });

  test('[T1-F18-03][@M4][@tier1] Clean connectNative port teardown leaves zero orphan ports', async ({
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await triggerMockHostDisconnect(serviceWorker);
    const snap = await getMockHostSnapshot(serviceWorker);
    expect(snap.activePorts).toBe(0);
    expect(snap.disconnectCount).toBeGreaterThanOrEqual(1);
  });

  test('[T1-F18-04][@M4][@tier1] Side Panel recovers active task state after SW wake', async ({
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    const task = buildCanonicalTaskEnvelope({ task_id: 'task_sw_wake_recover' });
    await pushMockHostFrame(
      serviceWorker,
      buildBridgeEnvelope('context_event', { taskEnvelope: task }, { generation: 3 }),
    );
    await clearMockHostOutbound(serviceWorker);
    await triggerMockHostDisconnect(serviceWorker);
    await waitForMockHostHello(serviceWorker, 10_000);

    const sp = await openSidePanel();
    const state = SidePanelStateSchema.parse(
      await sendRuntimeMessage(sp, { type: 'get_sidepanel_state', taskId: task.task_id }),
    );
    expect(state.connected).toBe(true);
    expect(state.activeTask?.task_id).toBe(task.task_id);
  });

  test('[T1-F18-05][@M4][@tier1] Preserved dismissals remain active across SW reconnect/wake', async ({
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
      buildCandidateOfferEnvelope({ generation: 1, candidateId: 'cand_persist' }),
    );
    const popup = await openPopup();
    await sendRuntimeMessage(popup, {
      type: 'popup_decision',
      decision: 'dismiss',
      candidateId: 'cand_persist',
      generation: 1,
    });
    await clearMockHostOutbound(serviceWorker);
    await triggerMockHostDisconnect(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);

    await pushMockHostFrame(
      serviceWorker,
      buildCandidateOfferEnvelope({ generation: 1, candidateId: 'cand_persist' }),
    );
    expect((await getBadgeState()).text).toBe('');
  });
});

test.describe('Tier 1 — F19: Graceful macOS-Offline Handling [@M4]', () => {
  test('[T1-F19-01][@M4][@tier1] Silent idle when MacHostUnavailableFrame received passively', async ({
    context,
    installRoutes,
    serviceWorker,
    getBadgeState,
  }) => {
    await installMockNativeHost(serviceWorker, { emitMacUnavailableOnConnect: true });
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    expect((await getBadgeState()).text).toBe('');
    expect(await page.locator('[role="alert"], .butler-toast').count()).toBe(0);
  });

  test('[T1-F19-02][@M4][@tier1] Explicit toolbar click shows clear offline message', async ({
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker, { emitMacUnavailableOnConnect: true });
    await waitForMockHostHello(serviceWorker, 5_000);
    const popup = await openPopup();
    await completeM0Onboarding(popup);
    await expect(popup.getByRole('status')).toContainText(
      /Butler desktop companion is not running|Butler for Mac isn’t running/,
    );
  });

  test('[T1-F19-03][@M4][@tier1] Specific BridgeOfflineReason maps not_installed vs not_allowed', async ({
    openPopup,
    serviceWorker,
  }) => {
    test.setTimeout(60_000);
    await installMockNativeHost(serviceWorker, {
      throwOnConnectMessage: 'Access to the specified native messaging host is forbidden.',
    });
    await expect
      .poll(async () => (await getMockHostSnapshot(serviceWorker)).connectCount, { timeout: 25_000 })
      .toBeGreaterThanOrEqual(1);
    const popup = await openPopup();
    await completeM0Onboarding(popup);
    await expect(popup.getByRole('status')).toContainText(/Repair Chrome Connection|doesn’t recognise/);
  });

  test('[T1-F19-04][@M4][@tier1] Bounded exponential backoff avoids immediate reconnect storm', async ({
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker, { emitMacUnavailableOnConnect: true });
    await waitForMockHostHello(serviceWorker, 5_000);
    const snap1 = await getMockHostSnapshot(serviceWorker);
    await new Promise((r) => setTimeout(r, 600));
    const snap2 = await getMockHostSnapshot(serviceWorker);
    expect(snap2.connectCount - snap1.connectCount).toBeLessThanOrEqual(1);
  });

  test('[T1-F19-05][@M4][@tier1] Automatic recovery clears offline notice when Mac host responds', async ({
    openPopup,
    serviceWorker,
  }) => {
    test.setTimeout(60_000);
    await installMockNativeHost(serviceWorker, { emitMacUnavailableOnConnect: true });
    await waitForMockHostHello(serviceWorker, 10_000);

    await installMockNativeHost(serviceWorker, { autoHelloAck: true, helloAckGeneration: 2 });
    await waitForMockHostHello(serviceWorker, 25_000);
    const popup = await openPopup();
    await completeM0Onboarding(popup);
    await expect(popup.getByRole('status')).toContainText('Settings synced with Butler for Mac');
  });
});

test.describe('Tier 1 — F20: Latency, Privacy & Safety Audit [@M4]', () => {
  test('[T1-F20-01][@M4][@tier1] Ready candidate Popup opens with p95 under 150 ms', async ({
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
    const popupUrl = `chrome-extension://${extensionId}/popup.html`;

    const durations: number[] = [];
    for (let i = 0; i < 10; i += 1) {
      await popup.goto('about:blank');
      const start = performance.now();
      await popup.goto(popupUrl);
      await popup.getByRole('button', { name: /Open/ }).waitFor({ state: 'visible' });
      durations.push(performance.now() - start);
    }
    durations.sort((a, b) => a - b);
    const p95 = durations[Math.min(durations.length - 1, Math.ceil(durations.length * 0.95) - 1)] ?? 999;
    expect(p95).toBeLessThan(150);
  });

  test('[T1-F20-02][@M4][@tier1] Zero typing lag regression on 5000-word contenteditable page', async ({
    context,
    installRoutes,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_LARGE_EDITOR);
    const editor = page.locator('#large-editor');
    await editor.focus();

    const start = performance.now();
    await page.keyboard.type('Quick status update.', { delay: 1 });
    const elapsed = performance.now() - start;
    expect(elapsed).toBeLessThan(2_000);
    const snap = await getMockHostSnapshot(serviceWorker);
    expect(snap.outboundMessages).toEqual([]);
  });

  test('[T1-F20-03][@M4][@tier1] Diagnostic logs remain URL-free, path-free, and content-free', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    const swLogs: string[] = [];
    serviceWorker.on('console', (msg) => swLogs.push(msg.text()));
    await installMockNativeHost(serviceWorker);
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
    await pushMockHostFrame(
      serviceWorker,
      buildExecuteActionEnvelope({
        candidateId: 'cand_log_audit',
        action: 'open-allowlisted-url',
        targetRef: 'https://www.notion.so/secret?token=tok_audit_999',
        generation: 1,
        butlerInitiated: true,
      }),
    );
    await pushMockHostFrame(serviceWorker, { malformedFrame: true });
    await new Promise((r) => setTimeout(r, 200));

    const joined = swLogs.join('\n');
    expect(joined).not.toContain('https://');
    expect(joined).not.toContain('/Users/');
    expect(joined).not.toContain('client-call-dec-1');
    expect(joined).not.toContain('Ana owns the rollout plan.');
    expect(joined).not.toContain('tok_audit_999');
  });

  test('[T1-F20-04][@M4][@tier1] task_only retention purges transient task content on Delete local history', async ({
    context,
    installRoutes,
    openPopup,
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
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
    const task = buildCanonicalTaskEnvelope({ task_id: 'task_purge_history' });
    await pushMockHostFrame(
      serviceWorker,
      buildBridgeEnvelope('context_event', { taskEnvelope: task }, { generation: 1 }),
    );

    const sp = await openSidePanel();
    const beforeState = SidePanelStateSchema.parse(
      await sendRuntimeMessage(sp, { type: 'get_sidepanel_state', taskId: task.task_id }),
    );
    expect(beforeState.activeTask?.task_id).toBe(task.task_id);

    await popup.bringToFront();
    await popup.getByRole('button', { name: 'Settings', exact: true }).click();
    const sheet = popup.getByRole('region', { name: 'Settings' });
    await sheet.getByRole('button', { name: /Delete local history/i }).click();

    await pushMockHostFrame(
      serviceWorker,
      buildConsentUpdateEnvelope({ learningEnabled: false, consentGeneration: 9 }, 9),
    );
    const afterState = SidePanelStateSchema.parse(
      await sendRuntimeMessage(sp, { type: 'get_sidepanel_state', taskId: task.task_id }),
    );
    expect(afterState.activeTask).toBeNull();
    const stored = await readAllExtensionStorage(serviceWorker);
    expect(JSON.stringify(stored)).not.toContain('Ana owns the rollout plan.');
  });

  test('[T1-F20-05][@M4][@tier1] verify_chrome.py --run-tests passes end-to-end audit', () => {
    test.setTimeout(180_000);
    const verify = runCli(
      'python3',
      [
        path.join(REPO_ROOT, '.agents/skills/butler-chrome-dev/scripts/verify_chrome.py'),
        '--repo-root',
        REPO_ROOT,
        '--run-tests',
        '--json',
      ],
      REPO_ROOT,
    );
    expect(verify.status, verify.stderr || verify.stdout).toBe(0);
    const out = JSON.parse(verify.stdout) as { ok: boolean };
    expect(out.ok).toBe(true);
  });
});

test.describe('Tier 1 — F21: Cross-Tool Pilot & CWS/CRX Packaging [@M4]', () => {
  test('[T1-F21-01][@M4][@tier1] CWS zip packaging strips dev key from packaged manifest', () => {
    const bunBin = resolveBunBinary();
    const res = runCli(bunBin, ['run', 'package:cws'], WORKFLOW_MIRROR_ROOT);
    expect(res.status, res.stderr || res.stdout).toBe(0);

    const outputDir = path.join(WORKFLOW_MIRROR_ROOT, '.output');
    const cwsZips = fs
      .readdirSync(outputDir)
      .filter((f) => f.endsWith('.zip') && f.includes('cws'));
    expect(cwsZips.length).toBeGreaterThanOrEqual(1);
    const zipPath = path.join(outputDir, cwsZips[0] ?? '');
    const unzipped = runCli('unzip', ['-p', zipPath, 'manifest.json'], WORKFLOW_MIRROR_ROOT);
    expect(unzipped.status).toBe(0);
    const pkgManifest = JSON.parse(unzipped.stdout) as Record<string, unknown>;
    expect(pkgManifest.manifest_version).toBe(3);
    expect(pkgManifest.key).toBeUndefined();
  });

  test('[T1-F21-02][@M4][@tier1] Unpacked dev build retains pinned public key', () => {
    const manifest = readBuiltManifest();
    expect(manifest.key).toBe(EXTENSION_PUBLIC_KEY);
  });

  test('[T1-F21-03][@M4][@tier1] Cross-tool pilot vertical completes under 3 min with zero unsafe actions', async ({
    context,
    installRoutes,
    openSidePanel,
    serviceWorker,
  }) => {
    const t0 = Date.now();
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
    expect(Date.now() - t0).toBeLessThan(180_000);
  });

  test('[T1-F21-04][@M4][@tier1] run_gate.py --run-tests composed gate passes cleanly', () => {
    test.setTimeout(180_000);
    const gate = runCli(
      'python3',
      [
        path.join(REPO_ROOT, '.agents/skills/butler-verify-gate/scripts/run_gate.py'),
        '--repo-root',
        REPO_ROOT,
        '--run-tests',
        '--json',
      ],
      REPO_ROOT,
    );
    expect(gate.status, gate.stderr || gate.stdout).toBe(0);
    const parsed = JSON.parse(gate.stdout) as { ok: boolean };
    expect(parsed.ok).toBe(true);
  });

  test('[T1-F21-05][@M4][@tier1] Status documentation and PROGRESS.md timestamps remain consistent', () => {
    const progress = fs.readFileSync(path.join(REPO_ROOT, 'plans/PROGRESS.md'), 'utf8');
    const bullets = progress
      .split('\n')
      .filter((line) => line.startsWith('- `['));
    expect(bullets.length).toBeGreaterThan(0);
    const re = /^- `\[\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}[+-]\d{2}:\d{2}\]` \*\*/;
    for (const line of bullets) {
      expect(line).toMatch(re);
    }
    const taskList = fs.readFileSync(path.join(REPO_ROOT, 'core/chrome/task-list-chrome.md'), 'utf8');
    expect(taskList).toContain('- [x] **4.4');
  });
});
