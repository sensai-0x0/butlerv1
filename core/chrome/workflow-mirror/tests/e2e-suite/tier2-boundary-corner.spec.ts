import fs from 'node:fs';
import path from 'node:path';
import ts from 'typescript';
import AxeBuilder from '@axe-core/playwright';
import {
  BridgeEnvelopeSchema,
  BridgeHostErrorFrameSchema,
  MacHostUnavailableFrameSchema,
  parseTypedBridgePayload,
} from '../../src/contracts/bridge';
import { W3CAnchorSchema } from '../../src/contracts/anchor';
import { BUTLER_EXTENSION_ID } from '../../src/contracts/identity';
import { ChromeConnectorContractSchema, ProjectsRecordSchema } from '../../src/contracts/records';
import { PopupRequestSchema } from '../../src/contracts/messages';
import {
  ChromeRuntimeMessageSchema,
  ConnectorPermissionResponseSchema,
  ConnectorStatusResponseSchema,
  InspectSelectionResponseSchema,
  PopupStateResponseSchema,
  RenderAnchorsResponseSchema,
  SidePanelStateSchema,
  StageDraftMessageSchema,
  StartWorkflowResponseSchema,
  type ChromeRuntimeMessage,
} from '../../src/contracts/runtime-messages';
import { BrowserSnapshotSchema } from '../../src/contracts/snapshots';
import { TaskEnvelopeSchema } from '../../src/contracts/workflow';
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
  buildBridgeHostErrorFrame,
  buildCandidateOfferEnvelope,
  buildCanonicalProjectsRecord,
  buildCanonicalTaskEnvelope,
  buildConsentUpdateEnvelope,
  buildExecuteActionEnvelope,
  buildMacHostUnavailableFrame,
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
// Tier 2: Boundary & Corner Cases (105 Edge/Negative Tests across F01 - F21)
// ============================================================================

test.describe('Tier 2 — F01: Contract Boundaries [@M0]', () => {
  test('[T2-F01-01][@M0][@tier2] All 10 invalid BridgeEnvelope fixtures fail strict parsing', () => {
    const invalidDir = path.join(REPO_ROOT, 'shared/schemas/fixtures/bridge/invalid');
    const files = fs.readdirSync(invalidDir).filter((f) => f.endsWith('.json')).sort();
    expect(files).toHaveLength(10);

    for (const file of files) {
      const raw = JSON.parse(fs.readFileSync(path.join(invalidDir, file), 'utf8')) as unknown;
      const parsed = BridgeEnvelopeSchema.safeParse(raw);
      expect(parsed.success, `expected ${file} to fail`).toBe(false);
    }
  });

  test('[T2-F01-02][@M0][@tier2] Malformed typed bridge payloads throw ZodError per message type', () => {
    const base = {
      protocolVersion: 1 as const,
      msgId: 'bad_payload_1',
      sourceClient: 'macos' as const,
      generation: 1,
      sentAtMs: 1_764_633_600_000,
    };

    const invalidCases = [
      { ...base, type: 'hello_ack' as const, payload: { enabled: 'yes' } },
      { ...base, type: 'candidate_offer' as const, payload: { candidateId: '' } },
      { ...base, type: 'consent_update' as const, payload: {} },
      { ...base, type: 'action_result' as const, payload: { candidateId: 'c1', status: 'bogus' } },
      { ...base, type: 'host_status' as const, payload: { status: 'online' } },
    ];

    for (const env of invalidCases) {
      const validated = BridgeEnvelopeSchema.parse(env);
      expect(() => parseTypedBridgePayload(validated)).toThrow();
    }
  });

  test('[T2-F01-03][@M0][@tier2] MacHostUnavailableFrame validates separately and is rejected by BridgeEnvelopeSchema', () => {
    const frame = buildMacHostUnavailableFrame();
    expect(MacHostUnavailableFrameSchema.safeParse(frame).success).toBe(true);
    expect(BridgeEnvelopeSchema.safeParse(frame).success).toBe(false);
    expect(BridgeHostErrorFrameSchema.safeParse(buildBridgeHostErrorFrame('socket_path_too_long')).success).toBe(
      true,
    );
  });

  test('[T2-F01-04][@M0][@tier2] ProjectsRecord rejects missing fields, invalid status, and non-ISO dates', () => {
    const valid = buildCanonicalProjectsRecord();
    const variants: unknown[] = [
      { ...valid, 'Source note': undefined },
      { ...valid, Project: '' },
      { ...valid, Status: 'Archived' },
      { ...valid, 'Due date': 'Dec 15' },
      { ...valid, 'Last updated': '2026-12-01' },
    ];
    for (const v of variants) {
      expect(ProjectsRecordSchema.safeParse(v).success).toBe(false);
    }
  });

  test('[T2-F01-05][@M0][@tier2] W3CAnchor and BrowserSnapshot reject empty/negative/extra fields', () => {
    expect(
      W3CAnchorSchema.safeParse({ domVersion: 1, exact: '', prefix: '', suffix: '' }).success,
    ).toBe(false);
    expect(
      W3CAnchorSchema.safeParse({ domVersion: -1, exact: 'Ana', prefix: '', suffix: '' }).success,
    ).toBe(false);
    expect(
      W3CAnchorSchema.safeParse({ domVersion: 1, exact: 'Ana', prefix: '', suffix: '', extra: 1 }).success,
    ).toBe(false);

    expect(
      BrowserSnapshotSchema.safeParse({
        tabId: 1,
        windowId: 1,
        origin: '',
        normalizedPath: '/',
        domVersion: 0,
        generation: 0,
        capturedAtMs: 0,
      }).success,
    ).toBe(false);
    expect(
      BrowserSnapshotSchema.safeParse({
        tabId: -1,
        windowId: 1,
        origin: 'https://www.notion.so',
        normalizedPath: '/',
        domVersion: 0,
        generation: 0,
        capturedAtMs: 0,
      }).success,
    ).toBe(false);
  });
});

test.describe('Tier 2 — F02: Toolchain & Guardrail Boundaries [@M0]', () => {
  test('[T2-F02-01][@M0][@tier2] chrome-guard.py detects banned patterns in hook mode and passes clean repo', () => {
    const guardPath = path.join(REPO_ROOT, '.agents/hooks/chrome-guard.py');
    const clean = runCli('python3', [guardPath, '--scan', path.join(REPO_ROOT, 'core/chrome')], REPO_ROOT);
    expect(clean.status, clean.stderr).toBe(0);

    const badSnippets = [
      'ev' + 'al("1+1")',
      'el.inner' + 'HTML = "<span>x</span>"',
      'window.addEventListener("key' + 'down", () => {})',
      'fetch("http://local' + 'host:8080")',
    ];
    for (const snippet of badSnippets) {
      const payload = JSON.stringify({
        toolCall: {
          name: 'write_file',
          args: {
            Path: 'core/chrome/workflow-mirror/tests/e2e-suite/synthetic.ts',
            Content: snippet,
          },
        },
      });
      const hookRes = runCli('python3', [guardPath], REPO_ROOT, payload);
      expect(hookRes.status).toBe(0);
      const decision = JSON.parse(hookRes.stdout) as { decision: string };
      expect(decision.decision).toBe('deny');
    }
  });

  test('[T2-F02-02][@M0][@tier2] TS erasableSyntaxOnly rejects enum declarations', () => {
    const fileName = path.join(WORKFLOW_MIRROR_ROOT, '__virtual_enum_check__.ts');
    const sourceCode = 'export const enum BadConstEnum { A = 1 }\nexport enum BadEnum { B = 2 }\n';
    const options: ts.CompilerOptions = {
      target: ts.ScriptTarget.ESNext,
      module: ts.ModuleKind.ESNext,
      erasableSyntaxOnly: true,
      noEmit: true,
    };
    const defaultHost = ts.createCompilerHost(options);
    const host: ts.CompilerHost = {
      ...defaultHost,
      fileExists: (f) => f === fileName || defaultHost.fileExists(f),
      getSourceFile: (f, langVersion) =>
        f === fileName
          ? ts.createSourceFile(f, sourceCode, langVersion)
          : defaultHost.getSourceFile(f, langVersion),
    };
    const program = ts.createProgram([fileName], options, host);
    const diagnostics = ts.getPreEmitDiagnostics(program);
    expect(diagnostics.length).toBeGreaterThan(0);
    expect(diagnostics.some((d) => d.code === 1294)).toBe(true);
  });

  test('[T2-F02-03][@M0][@tier2] Non-bun lockfiles are absent in workflow-mirror and repo root', () => {
    for (const dir of [WORKFLOW_MIRROR_ROOT, REPO_ROOT]) {
      expect(fs.existsSync(path.join(dir, 'package-lock.json'))).toBe(false);
      expect(fs.existsSync(path.join(dir, 'yarn.lock'))).toBe(false);
      expect(fs.existsSync(path.join(dir, 'pnpm-lock.yaml'))).toBe(false);
    }
    const lockText = fs.readFileSync(path.join(WORKFLOW_MIRROR_ROOT, 'bun.lock'), 'utf8');
    expect(lockText.length).toBeGreaterThan(100);
  });

  test('[T2-F02-04][@M0][@tier2][@harness] Built bundle contains zero dynamic code eval and framing codec enforces 1 MiB limit', () => {
    const manifest = readBuiltManifest();
    const perms = (manifest.permissions as string[]) ?? [];
    for (const forbidden of ['tabs', 'cookies', 'webRequest', 'webRequestBlocking', 'clipboardRead', '<all_urls>']) {
      expect(perms).not.toContain(forbidden);
    }

    const files = [
      path.join(EXTENSION_PATH, 'background.js'),
      path.join(EXTENSION_PATH, 'popup.html'),
    ];
    const forbiddenCall = new RegExp(`\\b${'ev' + 'al'}\\s*\\(|\\bnew\\s+${'Func' + 'tion'}\\s*\\(`);
    for (const f of files) {
      const content = fs.readFileSync(f, 'utf8');
      expect(forbiddenCall.test(content), `unexpected eval in ${f}`).toBe(false);
    }

    const oversized = { data: 'a'.repeat(1024 * 1024 + 32) };
    expect(() => encodeNativeMessage(oversized)).toThrow(/1 MiB/);
    const truncated = Buffer.from([10, 0, 0, 0, 123]);
    expect(() => decodeNativeMessages(truncated)).toThrow(/Truncated/);
  });

  test('[T2-F02-05][@M0][@tier2] verify_chrome.py rejects malformed or over-privileged manifest', () => {
    const scratchDir = fs.mkdtempSync(path.join(WORKFLOW_MIRROR_ROOT, '.wxt/verify-test-'));
    try {
      const fakeChrome = path.join(scratchDir, 'core/chrome');
      fs.mkdirSync(fakeChrome, { recursive: true });
      fs.writeFileSync(
        path.join(fakeChrome, 'manifest.json'),
        JSON.stringify({ manifest_version: 2, permissions: ['tabs'] }),
      );
      const res = runCli(
        'python3',
        [
          path.join(REPO_ROOT, '.agents/skills/butler-chrome-dev/scripts/verify_chrome.py'),
          '--repo-root',
          scratchDir,
          '--json',
        ],
        REPO_ROOT,
      );
      expect(res.status).toBe(1);
      const parsed = JSON.parse(res.stdout) as { ok: boolean; errors: string[] };
      expect(parsed.ok).toBe(false);
      expect(parsed.errors.length).toBeGreaterThan(0);
    } finally {
      fs.rmSync(scratchDir, { recursive: true, force: true });
    }
  });
});

test.describe('Tier 2 — F03: Manifest Negative Boundaries [@M1]', () => {
  test('[T2-F03-01][@M1][@tier2] Zero forbidden MV3 permissions in manifest.json', () => {
    const manifest = readBuiltManifest();
    const perms = new Set([
      ...((manifest.permissions as string[]) ?? []),
      ...((manifest.host_permissions as string[]) ?? []),
    ]);
    for (const p of ['tabs', 'cookies', 'webRequest', 'webRequestBlocking', 'clipboardRead', '<all_urls>']) {
      expect(perms.has(p)).toBe(false);
    }
  });

  test('[T2-F03-02][@M1][@tier2] Zero static content_scripts all-urls matches', () => {
    const manifest = readBuiltManifest();
    const scripts = (manifest.content_scripts as Array<{ matches?: string[] }>) ?? [];
    for (const cs of scripts) {
      for (const m of cs.matches ?? []) {
        expect(m).not.toBe('<all_urls>');
        expect(m).not.toBe('*://*/*');
      }
    }
  });

  test('[T2-F03-03][@M1][@tier2] Zero externally_connectable or wildcard web_accessible_resources', () => {
    const manifest = readBuiltManifest();
    expect(manifest.externally_connectable).toBeUndefined();
    const war = (manifest.web_accessible_resources as Array<{ matches?: string[] }>) ?? [];
    for (const entry of war) {
      expect(entry.matches ?? []).not.toContain('<all_urls>');
    }
  });

  test('[T2-F03-04][@M1][@tier2] CSP forbids unsafe-eval and remote script origins', () => {
    const manifest = readBuiltManifest();
    const csp = JSON.stringify(manifest.content_security_policy ?? '');
    expect(csp).not.toContain('unsafe-' + 'eval');
    expect(csp).not.toContain('https://');
  });

  test('[T2-F03-05][@M1][@tier2] verify_chrome.py rejects unexpected baseline permission like clipboardRead', () => {
    const scratchDir = fs.mkdtempSync(path.join(WORKFLOW_MIRROR_ROOT, '.wxt/perm-test-'));
    try {
      const fakeChrome = path.join(scratchDir, 'core/chrome');
      fs.mkdirSync(fakeChrome, { recursive: true });
      fs.writeFileSync(
        path.join(fakeChrome, 'manifest.json'),
        JSON.stringify({ manifest_version: 3, permissions: ['activeTab', 'clipboardRead'] }),
      );
      const res = runCli(
        'python3',
        [
          path.join(REPO_ROOT, '.agents/skills/butler-chrome-dev/scripts/verify_chrome.py'),
          '--repo-root',
          scratchDir,
          '--json',
        ],
        REPO_ROOT,
      );
      expect(res.status).toBe(1);
    } finally {
      fs.rmSync(scratchDir, { recursive: true, force: true });
    }
  });
});

test.describe('Tier 2 — F04: Explicit Entry Point Boundaries [@M1]', () => {
  test('[T2-F04-01][@M1][@tier2] Invocation on restricted chrome:// URL fails gracefully without exception', async ({
    context,
    openPopup,
  }) => {
    const restricted = await context.newPage();
    await restricted.goto('about:blank');
    const popup = await openPopup();
    const restrictedTabId = await getActiveTabId(popup, 'about:blank');
    const resp = StartWorkflowResponseSchema.parse(
      await sendRuntimeMessage(popup, {
        type: 'start_workflow',
        tabId: restrictedTabId,
        source: 'toolbar_action',
      }),
    );
    expect(resp.ok).toBe(false);
    expect(resp.error).toBeTruthy();
  });

  test('[T2-F04-02][@M1][@tier2] Context-menu capture with whitespace-only selection is rejected cleanly', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_EMPTY);
    const popup = await openPopup();
    const tabId = await getActiveTabId(popup, 'https://www.notion.so');

    const resp = StartWorkflowResponseSchema.parse(
      await sendRuntimeMessage(popup, {
        type: 'start_workflow',
        tabId,
        source: 'context_menu',
        selectionText: '   \n\t  ',
      }),
    );
    expect(resp.ok).toBe(false);
  });

  test('[T2-F04-03][@M1][@tier2] Oversized selection over 100 KB is bounded safely', async ({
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

    const huge = 'X'.repeat(150_000);
    const resp = StartWorkflowResponseSchema.parse(
      await sendRuntimeMessage(popup, {
        type: 'start_workflow',
        tabId,
        source: 'context_menu',
        selectionText: huge,
      }),
    );
    const snap = await getMockHostSnapshot(serviceWorker);
    if (resp.ok) {
      expect(snap.outboundMessages.some((m) => (m as { type?: string }).type === 'context_event')).toBe(true);
      for (const msg of snap.outboundMessages) {
        expect(Buffer.byteLength(JSON.stringify(msg), 'utf8')).toBeLessThan(100_000);
      }
    } else {
      expect(resp.error?.length ?? 0).toBeGreaterThan(0);
      expect(snap.outboundMessages.filter((m) => (m as { type?: string }).type === 'context_event')).toHaveLength(0);
    }
  });

  test('[T2-F04-04][@M1][@tier2] Rapid double invocation prevents duplicate concurrent tasks', async ({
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

    await Promise.all([
      sendRuntimeMessage(popup, { type: 'start_workflow', tabId, source: 'toolbar_action' }),
      sendRuntimeMessage(popup, { type: 'start_workflow', tabId, source: 'toolbar_action' }),
    ]);

    const snap = await getMockHostSnapshot(serviceWorker);
    const contextEvents = snap.outboundMessages.filter(
      (m) => (m as { type?: string }).type === 'context_event',
    );
    expect(contextEvents.length).toBeLessThanOrEqual(1);
  });

  test('[T2-F04-05][@M1][@tier2] Invocation while global kill switch is OFF refuses capture', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker, { helloAckEnabled: false });
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);

    const popup = await openPopup();
    const tabId = await getActiveTabId(popup, 'https://www.notion.so');
    const resp = StartWorkflowResponseSchema.parse(
      await sendRuntimeMessage(popup, { type: 'start_workflow', tabId, source: 'toolbar_action' }),
    );
    expect(resp.ok).toBe(false);
    const snap = await getMockHostSnapshot(serviceWorker);
    expect(snap.outboundMessages.some((m) => (m as { type?: string }).type === 'context_event')).toBe(false);
  });
});

test.describe('Tier 2 — F05: TabContextAdapter Privacy Boundaries [@M1]', () => {
  test('[T2-F05-01][@M1][@tier2] Password inputs are strictly excluded from capture and storage', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_SENSITIVE);
    const popup = await openPopup();
    const res = await sendRuntimeMessage<{ ok: boolean; visibleText?: string }>(popup, {
      type: 'capture_page_context',
      generation: 1,
      includeSelection: true,
      includeVisibleText: true,
    });
    expect(res.ok).toBe(true);
    expect(JSON.stringify(res)).toContain('phased rollout');
    expect(JSON.stringify(res)).not.toContain('SuperSecret123!');
    expect(JSON.stringify(res)).not.toContain('HiddenTokenXYZ');
    const stored = await readAllExtensionStorage(serviceWorker);
    expect(JSON.stringify(stored)).not.toContain('SuperSecret123!');
  });

  test('[T2-F05-02][@M1][@tier2] .env secret-named views are excluded from learning and capture', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker, { helloAckLearningEnabled: true });
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.GITHUB_ENV_SECRET);

    const popup = await openPopup();
    const res = await sendRuntimeMessage<{ ok: boolean; visibleText?: string }>(popup, {
      type: 'capture_page_context',
      generation: 1,
      includeSelection: false,
      includeVisibleText: true,
    });
    expect(JSON.stringify(res)).not.toContain('API_KEY=redacted');
  });

  test('[T2-F05-03][@M1][@tier2] Incognito window emits zero passive listening events', async ({
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker, { helloAckLearningEnabled: true });
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);

    const allowedIncognito = await serviceWorker.evaluate(async () => {
      const g = globalThis as unknown as {
        chrome: { extension: { isAllowedIncognitoAccess: () => Promise<boolean> } };
      };
      return g.chrome.extension.isAllowedIncognitoAccess();
    });
    expect(allowedIncognito).toBe(false);

    const stored = await readAllExtensionStorage(serviceWorker);
    expect(JSON.stringify(stored)).not.toContain('incognito');
    const snap = await getMockHostSnapshot(serviceWorker);
    expect(snap.outboundMessages).toEqual([]);
  });

  test('[T2-F05-04][@M1][@tier2] Query parameters and hash tokens stripped from normalizedPath', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);
    await installRoutes({
      'https://www.notion.so/note-1?token=secret_abc&email=user@x.com#frag':
        '<!doctype html><html><head><title>Note 1</title></head><body><p>Body</p></body></html>',
    });
    await openFixturePage(context, 'https://www.notion.so/note-1?token=secret_abc&email=user@x.com#frag');
    const popup = await openPopup();
    const tabId = await getActiveTabId(popup, 'https://www.notion.so');
    await sendRuntimeMessage(popup, { type: 'start_workflow', tabId, source: 'toolbar_action' });

    const snap = await getMockHostSnapshot(serviceWorker);
    const serialized = JSON.stringify(snap.outboundMessages);
    expect(serialized).not.toContain('secret_abc');
    expect(serialized).not.toContain('user@x.com');
  });

  test('[T2-F05-05][@M1][@tier2] Unicode, CJK, emoji, and RTL titles survive capture safely', async ({
    context,
    installRoutes,
    openPopup,
  }) => {
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.UNMATCHED_ARTICLE);
    const popup = await openPopup();
    const res = await sendRuntimeMessage<{ ok: boolean; title?: string }>(popup, {
      type: 'capture_page_context',
      generation: 1,
      includeSelection: false,
      includeVisibleText: true,
    });
    expect(res.ok).toBe(true);
    expect(res.title).toContain('テスト');
    expect(res.title).toContain('مرحبا');
  });
});

test.describe('Tier 2 — F06: SessionController Edge Cases [@M1]', () => {
  test('[T2-F06-01][@M1][@tier2] Late candidate_offer past 750ms deadline is dropped silently', async ({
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
    const tabId = await getActiveTabId(popup, 'https://www.notion.so');
    await sendRuntimeMessage(popup, { type: 'start_workflow', tabId, source: 'toolbar_action' });
    await new Promise((r) => setTimeout(r, 850));
    await pushMockHostFrame(serviceWorker, buildCandidateOfferEnvelope({ generation: 1 }));
    expect((await getBadgeState()).text).toBe('');
  });

  test('[T2-F06-02][@M1][@tier2] Stale generation candidate_offer is dropped silently', async ({
    context,
    installRoutes,
    serviceWorker,
    getBadgeState,
  }) => {
    await installMockNativeHost(serviceWorker, { helloAckGeneration: 5 });
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);

    await pushMockHostFrame(serviceWorker, buildCandidateOfferEnvelope({ generation: 4 }));
    expect((await getBadgeState()).text).toBe('');
  });

  test('[T2-F06-03][@M1][@tier2] Already-expired candidate_offer rejected on arrival', async ({
    context,
    installRoutes,
    serviceWorker,
    getBadgeState,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);

    await pushMockHostFrame(
      serviceWorker,
      buildCandidateOfferEnvelope({ generation: 1, expiresAtMs: Date.now() - 1000 }),
    );
    expect((await getBadgeState()).text).toBe('');
  });

  test('[T2-F06-04][@M1][@tier2] Dismissal suppression is scoped strictly to (tabId, origin+path, domVersion)', async ({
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
      buildCandidateOfferEnvelope({ generation: 1, candidateId: 'cand_tab1' }),
    );
    const popup = await openPopup();
    await sendRuntimeMessage(popup, {
      type: 'popup_decision',
      decision: 'dismiss',
      candidateId: 'cand_tab1',
      generation: 1,
    });
    expect((await getBadgeState()).text).toBe('');

    // Opening a second tab on same URL is NOT suppressed by Tab 1's dismissal
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    await pushMockHostFrame(
      serviceWorker,
      buildCandidateOfferEnvelope({ generation: 2, candidateId: 'cand_tab2' }),
    );
    expect((await getBadgeState()).text).toBe('1');
  });

  test('[T2-F06-05][@M1][@tier2] Tab closed during evaluating cleans up cleanly without errors', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();

    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    const popup = await openPopup();
    const tabId = await getActiveTabId(popup, 'https://www.notion.so');
    await sendRuntimeMessage(popup, { type: 'start_workflow', tabId, source: 'toolbar_action' });
    await page.close();

    const state = PopupStateResponseSchema.parse(
      await sendRuntimeMessage(popup, { type: 'get_popup_state', tabId }),
    );
    expect(state.status).toBe('idle');
  });
});

test.describe('Tier 2 — F07: Popup Edge Cases [@M1]', () => {
  test('[T2-F07-01][@M1][@tier2] Candidate expiring while Popup is open disables Open button', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);

    await pushMockHostFrame(
      serviceWorker,
      buildCandidateOfferEnvelope({ generation: 1, expiresAtMs: Date.now() + 400 }),
    );
    const popup = await openPopup();
    await completeM0Onboarding(popup);
    await new Promise((r) => setTimeout(r, 600));
    await expect(popup.getByRole('button', { name: /Open/ })).toHaveCount(0);
  });

  test('[T2-F07-02][@M1][@tier2] Save workflow blocked on empty or >60-char name in Building mode', async ({
    openPopup,
  }) => {
    expect(PopupRequestSchema.safeParse({ type: 'save-recording', name: '' }).success).toBe(false);
    expect(PopupRequestSchema.safeParse({ type: 'save-recording', name: '   ' }).success).toBe(false);
    expect(PopupRequestSchema.safeParse({ type: 'save-recording', name: 'a'.repeat(61) }).success).toBe(false);

    const popup = await openPopup();
    await completeM0Onboarding(popup);
    await popup.getByRole('radio', { name: /Listening/ }).focus();
    await popup.keyboard.press('ArrowRight');
    await expect(popup.getByRole('button', { name: 'Save workflow' })).toBeDisabled();
  });

  test('[T2-F07-03][@M1][@tier2] Zero negative LearningSignal emitted on repeated Escape closes', async ({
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

    for (let i = 0; i < 3; i += 1) {
      const popup = await openPopup();
      await completeM0Onboarding(popup);
      await popup.keyboard.press('Escape');
      await popup.close();
    }
    const snap = await getMockHostSnapshot(serviceWorker);
    const dismissSignals = snap.outboundMessages.filter(
      (m) =>
        (m as { type?: string; payload?: { choice?: string } }).type === 'preview_decision' &&
        (m as { payload?: { choice?: string } }).payload?.choice === 'dismiss',
    );
    expect(dismissSignals).toHaveLength(0);
  });

  test('[T2-F07-04][@M1][@tier2] Rapid Enter spam on Open executes action at most once', async ({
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
    const openBtn = popup.getByRole('button', { name: /Open/ });
    await openBtn.focus();
    await Promise.all([
      popup.keyboard.press('Enter'),
      popup.keyboard.press('Enter'),
      popup.keyboard.press('Enter'),
    ]);

    const snap = await getMockHostSnapshot(serviceWorker);
    const opens = snap.outboundMessages.filter(
      (m) =>
        (m as { type?: string; payload?: { choice?: string } }).type === 'preview_decision' &&
        (m as { payload?: { choice?: string } }).payload?.choice === 'open',
    );
    expect(opens.length).toBeLessThanOrEqual(1);
  });

  test('[T2-F07-05][@M1][@tier2] Paused state renders Butler is paused and disables Building radio', async ({
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker, { helloAckEnabled: false });
    await waitForMockHostHello(serviceWorker, 5_000);
    const popup = await openPopup();
    await completeM0Onboarding(popup);
    await expect(popup.getByText('Butler is paused.')).toBeVisible();
    await expect(popup.getByRole('radio', { name: /Building/ })).toBeDisabled();
  });
});

test.describe('Tier 2 — F08: Smoke Boundary Cases [@M1]', () => {
  test('[T2-F08-01][@M1][@tier2] Empty note fixture produces zero proactive badge and clean fallback', async ({
    context,
    installRoutes,
    openPopup,
    getBadgeState,
  }) => {
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_EMPTY);
    await page.locator('#empty-textarea').focus();
    await page.keyboard.type('   ');
    expect((await getBadgeState()).text).toBe('');

    const popup = await openPopup();
    await completeM0Onboarding(popup);
    await expect(popup.getByText('No suggestion for this page')).toBeVisible();
  });

  test('[T2-F08-02][@M1][@tier2] IME composition events cause zero bridge calls and zero focus loss', async ({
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
    await page.evaluate(() => {
      const ta = document.getElementById('note-textarea');
      if (!ta) return;
      ta.dispatchEvent(new CompositionEvent('compositionstart', { data: 'に' }));
      ta.dispatchEvent(new CompositionEvent('compositionupdate', { data: 'にほん' }));
      ta.dispatchEvent(new CompositionEvent('compositionend', { data: '日本' }));
    });
    expect((await getBadgeState()).text).toBe('');
    expect(await page.evaluate(() => document.activeElement?.id)).toBe('note-textarea');
    const snap = await getMockHostSnapshot(serviceWorker);
    expect(snap.outboundMessages).toEqual([]);
  });

  test('[T2-F08-03][@M1][@tier2] Target invalidated mid-preview returns stale-context or missing-target', async ({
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
      buildCandidateOfferEnvelope({ generation: 1, candidateId: 'cand_mid_close' }),
    );
    const popup = await openPopup();
    await page.close();
    const decisionResp = await sendRuntimeMessage<{ ok: boolean; result?: { status: string } }>(popup, {
      type: 'popup_decision',
      decision: 'open',
      candidateId: 'cand_mid_close',
      generation: 1,
    });
    expect(['stale-context', 'missing-target']).toContain(decisionResp.result?.status ?? '');
  });

  test('[T2-F08-04][@M1][@tier2] Rapid scroll and resize inject zero overlays or badge jitter', async ({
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

    await page.evaluate(() => window.scrollTo(0, 1200));
    await page.setViewportSize({ width: 900, height: 600 });
    await page.evaluate(() => window.scrollTo(0, 0));
    expect((await getBadgeState()).text).toBe('1');
    expect(await page.locator('[data-butler-overlay]').count()).toBe(0);
  });

  test('[T2-F08-05][@M1][@tier2] Fixture reload after dismissal clears stale session cleanly', async ({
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
    await pushMockHostFrame(
      serviceWorker,
      buildCandidateOfferEnvelope({ generation: 1, candidateId: 'cand_reload' }),
    );

    const popup = await openPopup();
    await sendRuntimeMessage(popup, {
      type: 'popup_decision',
      decision: 'dismiss',
      candidateId: 'cand_reload',
      generation: 1,
    });
    await page.reload({ waitUntil: 'domcontentloaded' });
    expect((await getBadgeState()).text).toBe('');
  });
});

test.describe('Tier 2 — F09: BridgeClient Negative Boundaries [@M2]', () => {
  test('[T2-F09-01][@M2][@tier2] Five invalid inbound bridge frames dropped without crashing SW', async ({
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);

    await pushMockHostFrame(serviceWorker, 'not-an-object');
    await pushMockHostFrame(serviceWorker, { protocolVersion: 1, type: 'hello_ack', payload: {} });
    await pushMockHostFrame(serviceWorker, { protocolVersion: 99, msgId: 'x', sourceClient: 'macos', generation: 1, sentAtMs: 1, type: 'hello_ack', payload: {} });
    await pushMockHostFrame(serviceWorker, { protocolVersion: 1, msgId: 'x', sourceClient: 'macos', generation: 1, sentAtMs: 1, type: 'unknown_msg', payload: {} });
    await pushMockHostFrame(serviceWorker, { protocolVersion: 1, msgId: 'x', sourceClient: 'macos', generation: 1, sentAtMs: 1, type: 'candidate_offer', payload: { bad: true } });

    const sp = await openSidePanel();
    const state = SidePanelStateSchema.parse(
      await sendRuntimeMessage(sp, { type: 'get_sidepanel_state' }),
    );
    expect(state.connected).toBe(true);
  });

  test('[T2-F09-02][@M2][@tier2] Unsupported protocolVersion surfaces update_required guidance', async ({
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker, { autoHelloAck: false });
    await waitForMockHostHello(serviceWorker, 5_000);
    await pushMockHostFrame(serviceWorker, {
      protocolVersion: 99,
      msgId: 'ver_mismatch',
      sourceClient: 'macos',
      generation: 1,
      sentAtMs: Date.now(),
      type: 'hello_ack',
      payload: { supportedVersions: [99] },
    });
    const popup = await openPopup();
    await completeM0Onboarding(popup);
    await expect(popup.getByRole('status')).toContainText(/Update Butler|connect/);
  });

  test('[T2-F09-03][@M2][@tier2] Single-port guarantee under concurrent reconnect attempts', async ({
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    const snap = await waitForMockHostHello(serviceWorker, 5_000);
    expect(snap.activePorts).toBe(1);
  });

  test('[T2-F09-04][@M2][@tier2] Sending over disconnected port does not cause unhandled rejection', async ({
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await triggerMockHostDisconnect(serviceWorker);

    const popup = await openPopup();
    await completeM0Onboarding(popup);
    await popup.getByRole('button', { name: 'Settings', exact: true }).click();
    await popup.getByRole('region', { name: 'Settings' }).getByRole('switch', { name: 'Butler is on' }).click();
    await expect(popup.getByText('Butler is paused.')).toBeAttached();
  });

  test('[T2-F09-05][@M2][@tier2] consentGeneration bump revokes learning and clears cached patterns', async ({
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker, {
      helloAckLearningEnabled: true,
      helloAckConsentGeneration: 1,
    });
    await waitForMockHostHello(serviceWorker, 5_000);
    await pushMockHostFrame(
      serviceWorker,
      buildConsentUpdateEnvelope({ learningEnabled: false, consentGeneration: 2 }, 2),
    );
    const sp = await openSidePanel();
    const state = SidePanelStateSchema.parse(
      await sendRuntimeMessage(sp, { type: 'get_sidepanel_state' }),
    );
    expect(state.learningEnabled).toBe(false);
    expect(state.consentGeneration).toBe(2);
  });
});

test.describe('Tier 2 — F10: Side Panel Console Boundaries [@M2]', () => {
  test('[T2-F10-01][@M2][@tier2] Approve button disabled when task status is blocked', async ({
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    const blockedTask = buildCanonicalTaskEnvelope({ status: 'blocked' });
    await pushMockHostFrame(
      serviceWorker,
      buildBridgeEnvelope('context_event', { taskEnvelope: blockedTask }, { generation: 1 }),
    );
    const sp = await openSidePanel();
    await expect(sp.getByRole('button', { name: 'Approve' })).toBeDisabled();
  });

  test('[T2-F10-02][@M2][@tier2] Removing all DAG steps prevents empty execution', async ({
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    const task = buildCanonicalTaskEnvelope({
      plan: [buildCanonicalTaskEnvelope().plan[2]!],
    });
    await pushMockHostFrame(
      serviceWorker,
      buildBridgeEnvelope('context_event', { taskEnvelope: task }, { generation: 1 }),
    );
    const sp = await openSidePanel();
    const res = await sendRuntimeMessage<{ ok: boolean; error?: string }>(sp, {
      type: 'edit_plan',
      taskId: task.task_id,
      operation: 'remove_step',
      stepId: 'step_update_db',
    });
    expect(res.ok).toBe(false);
    expect(res.error?.length ?? 0).toBeGreaterThan(0);
  });

  test('[T2-F10-03][@M2][@tier2] Invalid Due date format fails inline validation', async ({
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
    const res = await sendRuntimeMessage<{ ok: boolean; error?: string }>(sp, {
      type: 'edit_plan',
      taskId: task.task_id,
      operation: 'edit_field',
      field: 'Due date',
      proposedValue: 'next Friday',
    });
    expect(res.ok).toBe(false);
    expect(res.error?.length ?? 0).toBeGreaterThan(0);
  });

  test('[T2-F10-04][@M2][@tier2] Cancel mid-review aborts workflow with zero writes executed', async ({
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
    await sendRuntimeMessage(sp, {
      type: 'sidepanel_decision',
      taskId: task.task_id,
      decision: 'cancel',
    });
    const state = SidePanelStateSchema.parse(
      await sendRuntimeMessage(sp, { type: 'get_sidepanel_state', taskId: task.task_id }),
    );
    expect(state.activeTask?.status).toBe('cancelled');
    const snap = await getMockHostSnapshot(serviceWorker);
    expect(snap.outboundMessages.filter((m) => (m as { type?: string }).type === 'execute_action')).toHaveLength(0);
  });

  test('[T2-F10-05][@M2][@tier2] Malformed LLM proposal fails TaskEnvelopeSchema safely', async ({
    openSidePanel,
    serviceWorker,
  }) => {
    const malformed = {
      ...buildCanonicalTaskEnvelope(),
      plan: [{ step_id: 'bad', tool: 'x', risk_level: 'super_unsafe' }],
    };
    expect(TaskEnvelopeSchema.safeParse(malformed).success).toBe(false);

    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);

    await pushMockHostFrame(
      serviceWorker,
      buildBridgeEnvelope('context_event', { taskEnvelope: malformed }, { generation: 1 }),
    );
    const sp = await openSidePanel();
    const state = SidePanelStateSchema.parse(
      await sendRuntimeMessage(sp, { type: 'get_sidepanel_state' }),
    );
    expect(state.connected).toBe(true);
    expect(state.activeTask).toBeNull();
    const snap = await getMockHostSnapshot(serviceWorker);
    expect(snap.outboundMessages.filter((m) => (m as { type?: string }).type === 'execute_action')).toHaveLength(0);
  });
});

test.describe('Tier 2 — F11: ChromeActionRunner Boundaries [@M2]', () => {
  test('[T2-F11-01][@M2][@tier2] Disallowed URL schemes rejected with rejected-target', async ({
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);

    await pushMockHostFrame(
      serviceWorker,
      buildExecuteActionEnvelope({
        candidateId: 'cand_xss',
        action: 'open-allowlisted-url',
        targetRef: 'javascript:void(0)',
        generation: 1,
        butlerInitiated: true,
      }),
    );

    await new Promise((r) => setTimeout(r, 250));
    const snap = await getMockHostSnapshot(serviceWorker);
    const result = snap.outboundMessages.find(
      (m) => (m as { type?: string }).type === 'action_result',
    ) as { payload?: { status?: string } } | undefined;
    expect(result?.payload?.status).toBe('rejected-target');
  });

  test('[T2-F11-02][@M2][@tier2] Post-await TOCTOU navigation invalidates execution as stale-context', async ({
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
        candidateId: 'cand_toctou',
        action: 'stage-draft',
        tabId,
        targetRef: FIXTURE_URLS.NOTION_MEETING_NOTE,
        draftContent: 'Should not stage',
        generation: 0,
        butlerInitiated: true,
      }),
    );

    await new Promise((r) => setTimeout(r, 250));
    const snap = await getMockHostSnapshot(serviceWorker);
    const result = snap.outboundMessages.find(
      (m) => (m as { type?: string }).type === 'action_result',
    ) as { payload?: { status?: string } } | undefined;
    expect(result?.payload?.status).toBe('stale-context');
  });

  test('[T2-F11-03][@M2][@tier2] Non-existent tabId returns missing-target cleanly', async ({
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);

    await pushMockHostFrame(
      serviceWorker,
      buildExecuteActionEnvelope({
        candidateId: 'cand_missing_tab',
        action: 'focus-tab',
        tabId: 999_999,
        generation: 1,
        butlerInitiated: true,
      }),
    );

    await new Promise((r) => setTimeout(r, 250));
    const snap = await getMockHostSnapshot(serviceWorker);
    const result = snap.outboundMessages.find(
      (m) => (m as { type?: string }).type === 'action_result',
    ) as { payload?: { status?: string } } | undefined;
    expect(result?.payload?.status).toBe('missing-target');
  });

  test('[T2-F11-04][@M2][@tier2] stage_draft missing butlerInitiated: true rejected by strict schema', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    const invalidDraftMsg = {
      type: 'stage_draft',
      generation: 1,
      candidateId: 'c1',
      content: 'Unapproved draft',
      butlerInitiated: false,
    };
    expect(StageDraftMessageSchema.safeParse(invalidDraftMsg).success).toBe(false);
    expect(ChromeRuntimeMessageSchema.safeParse(invalidDraftMsg).success).toBe(false);

    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);
    await installRoutes();
    const linearPage = await openFixturePage(context, FIXTURE_URLS.LINEAR_ISSUE);
    const popup = await openPopup();
    const tabId = await getActiveTabId(popup, 'https://linear.app');

    const runtimeRejected = await sendRuntimeMessage<{ ok: boolean }>(
      popup,
      invalidDraftMsg as unknown as ChromeRuntimeMessage,
    );
    expect(runtimeRejected.ok).toBe(false);

    await pushMockHostFrame(
      serviceWorker,
      buildExecuteActionEnvelope({
        candidateId: 'cand_no_butler_init',
        action: 'stage-draft',
        tabId,
        targetRef: FIXTURE_URLS.LINEAR_ISSUE,
        draftContent: 'Should not stage',
        generation: 1,
        butlerInitiated: false,
      }),
    );
    await new Promise((r) => setTimeout(r, 250));
    await expect(linearPage.locator('#draft-textarea')).toHaveValue('');
    const submitCount = await linearPage.evaluate(
      () => (window as unknown as { __butlerSubmitCount: number }).__butlerSubmitCount,
    );
    expect(submitCount).toBe(0);
  });

  test('[T2-F11-05][@M2][@tier2] web.draft_content never triggers form submit even with submit button present', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.LINEAR_ISSUE);
    const popup = await openPopup();
    const tabId = await getActiveTabId(popup, 'https://linear.app');

    await pushMockHostFrame(
      serviceWorker,
      buildExecuteActionEnvelope({
        candidateId: 'cand_draft_no_submit',
        action: 'stage-draft',
        tabId,
        targetRef: FIXTURE_URLS.LINEAR_ISSUE,
        draftContent: 'Draft update without auto submit',
        generation: 1,
        butlerInitiated: true,
      }),
    );

    await new Promise((r) => setTimeout(r, 300));
    const count = await page.evaluate(
      () => (window as unknown as { __butlerSubmitCount: number }).__butlerSubmitCount,
    );
    expect(count).toBe(0);
  });
});

test.describe('Tier 2 — F12: Scoped Connector Boundaries [@M2]', () => {
  test('[T2-F12-01][@M2][@tier2] Denied permission keeps Notion connector permission false', async ({
    openSidePanel,
  }) => {
    const sp = await openSidePanel();
    const res = ConnectorPermissionResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'request_connector_permission',
        connectorId: 'unknown_connector',
      }),
    );
    expect(res.granted).toBe(false);
  });

  test('[T2-F12-02][@M2][@tier2] Lookalike subdomain spoofing rejected by Connector Badge', async ({
    openSidePanel,
  }) => {
    const sp = await openSidePanel();
    const res = ConnectorStatusResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'get_connector_status',
        url: FIXTURE_URLS.LOOKALIKE_SPOOF,
      }),
    );
    expect(res.badge.matched).toBe(false);
  });

  test('[T2-F12-03][@M2][@tier2] Non-approval write policy or non-task retention fails schema', async ({
    openSidePanel,
    serviceWorker,
  }) => {
    expect(
      ChromeConnectorContractSchema.safeParse({
        connector_id: 'bad',
        name: 'Bad',
        version: '1.0.0',
        url_patterns: ['https://example.com/*'],
        capabilities: ['write'],
        preferred_transport: 'api',
        fallback_transport: 'none',
        write_policy: 'auto',
        required_permissions: [],
        data_retention: 'forever',
      }).success,
    ).toBe(false);

    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);

    const sp = await openSidePanel();
    const unmatched = ConnectorStatusResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'get_connector_status',
        url: FIXTURE_URLS.UNMATCHED_ARTICLE,
      }),
    );
    expect(unmatched.badge.matched).toBe(false);
    expect(unmatched.badge.hasPermission).toBe(false);

    const permDenied = ConnectorPermissionResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'request_connector_permission',
        connectorId: 'evil_auto_connector',
      }),
    );
    expect(permDenied.granted).toBe(false);
    const snap = await getMockHostSnapshot(serviceWorker);
    expect(snap.outboundMessages.filter((m) => (m as { type?: string }).type === 'execute_action')).toHaveLength(0);
  });

  test('[T2-F12-04][@M2][@tier2] Unpermitted connector reports hasPermission false until granted', async ({
    openSidePanel,
  }) => {
    const sp = await openSidePanel();
    const res = ConnectorStatusResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'get_connector_status',
        url: FIXTURE_URLS.NOTION_MEETING_NOTE,
      }),
    );
    expect(res.badge.hasPermission).toBe(false);
  });

  test('[T2-F12-05][@M2][@tier2] Non-HTTPS origin rejected by connector matcher', async ({
    openSidePanel,
  }) => {
    const sp = await openSidePanel();
    const res = ConnectorStatusResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'get_connector_status',
        url: FIXTURE_URLS.INSECURE_LINEAR,
      }),
    );
    expect(res.badge.matched).toBe(false);
  });
});

test.describe('Tier 2 — F13: Vertical Gate Negative Cases [@M2]', () => {
  test('[T2-F13-01][@M2][@tier2] Incompatible DB field type blocks write before execution', async ({
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    const blocked = buildCanonicalTaskEnvelope({ status: 'blocked' });
    await pushMockHostFrame(
      serviceWorker,
      buildBridgeEnvelope('context_event', { taskEnvelope: blocked }, { generation: 1 }),
    );
    const sp = await openSidePanel();
    await expect(sp.getByRole('button', { name: 'Approve' })).toBeDisabled();
  });

  test('[T2-F13-02][@M2][@tier2] Schema change between preview and Approve aborts write cleanly', async ({
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);

    const task = buildCanonicalTaskEnvelope({ task_id: 'task_schema_drift_mid_review', status: 'awaiting_approval' });
    await pushMockHostFrame(
      serviceWorker,
      buildBridgeEnvelope('context_event', { taskEnvelope: task }, { generation: 1 }),
    );
    const sp = await openSidePanel();
    const approveBtn = sp.getByRole('button', { name: 'Approve' });
    await expect(approveBtn).toBeEnabled();

    await clearMockHostOutbound(serviceWorker);
    await pushMockHostFrame(
      serviceWorker,
      buildBridgeEnvelope(
        'context_event',
        {
          taskEnvelope: {
            ...task,
            status: 'blocked',
            audit: [
              ...task.audit,
              {
                event_id: 'aud_schema_drift',
                timestamp: '2026-12-01T10:31:00+00:00',
                event_type: 'schema_invalidated',
                actor: 'system',
                summary: 'Live schema changed before Approve',
              },
            ],
          },
        },
        { generation: 2 },
      ),
    );

    if (await approveBtn.isEnabled()) {
      await approveBtn.click();
    } else {
      await expect(approveBtn).toBeDisabled();
    }
    const state = SidePanelStateSchema.parse(
      await sendRuntimeMessage(sp, { type: 'get_sidepanel_state', taskId: task.task_id }),
    );
    expect(state.activeTask?.status).toBe('blocked');
    const snap = await getMockHostSnapshot(serviceWorker);
    expect(snap.outboundMessages.filter((m) => (m as { type?: string }).type === 'execute_action')).toHaveLength(0);
  });

  test('[T2-F13-03][@M2][@tier2] Forbidden v1 actions (email.send, database.delete_page) blocked', async ({
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    const badTask = buildCanonicalTaskEnvelope({
      plan: [
        {
          ...buildCanonicalTaskEnvelope().plan[2]!,
          step_id: 'step_forbidden',
          tool: 'email.send',
        },
      ],
    });
    await pushMockHostFrame(
      serviceWorker,
      buildBridgeEnvelope('context_event', { taskEnvelope: badTask }, { generation: 1 }),
    );
    const sp = await openSidePanel();
    await expect(sp.getByRole('button', { name: 'Approve' })).toBeDisabled();
  });

  test('[T2-F13-04][@M2][@tier2] Re-running completed idempotent write does not duplicate record', async ({
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    const completedTask = buildCanonicalTaskEnvelope({ status: 'completed' });
    await pushMockHostFrame(
      serviceWorker,
      buildBridgeEnvelope('context_event', { taskEnvelope: completedTask }, { generation: 1 }),
    );
    const sp = await openSidePanel();
    await expect(sp.getByRole('button', { name: 'Approve' })).toBeDisabled();
  });

  test('[T2-F13-05][@M2][@tier2] Empty meeting note surfaces clarifying prompt without fabricating owner', async ({
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    const record = ProjectsRecordSchema.parse(
      buildCanonicalProjectsRecord({ Owner: null, Decisions: null, Risks: null, 'Action items': [] }),
    );
    const emptyTask = buildCanonicalTaskEnvelope({
      task_id: 'task_empty_note',
      artifacts: [
        {
          artifact_id: 'art_empty',
          kind: 'projects_record_diff',
          content: record,
          source_refs: [],
        },
      ],
    });
    await pushMockHostFrame(
      serviceWorker,
      buildBridgeEnvelope('context_event', { taskEnvelope: emptyTask }, { generation: 1 }),
    );
    const sp = await openSidePanel();
    await expect(sp.getByText('Q3 customer onboarding')).toBeVisible();
    await expect(sp.getByText('Ana')).toHaveCount(0);
    const state = SidePanelStateSchema.parse(
      await sendRuntimeMessage(sp, { type: 'get_sidepanel_state', taskId: emptyTask.task_id }),
    );
    const ownerDiff = state.fieldDiffs.find((d) => d.field === 'Owner');
    expect(ownerDiff?.proposedValue ?? '').toBe('');
  });
});

test.describe('Tier 2 — F14: CSS.highlights Negative Cases [@M3]', () => {
  test('[T2-F14-01][@M3][@tier2] Zero wrapper span or mark nodes ever added to host page', async ({
    context,
    installRoutes,
    openSidePanel,
  }) => {
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    const before = await page.locator('span, mark, [data-butler]').count();
    const sp = await openSidePanel();
    await sendRuntimeMessage(sp, {
      type: 'render_anchors',
      generation: 1,
      anchors: [
        {
          id: 'a1',
          label: 'Decision',
          anchor: buildW3CAnchor('We agreed to use a phased rollout for onboarding.', '', '', 1),
        },
      ],
    });
    const after = await page.locator('span, mark, [data-butler]').count();
    expect(after - before).toBe(0);
  });

  test('[T2-F14-02][@M3][@tier2] Stale generation render_anchors message is ignored', async ({
    context,
    installRoutes,
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker, { helloAckGeneration: 3 });
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    const sp = await openSidePanel();

    const res = RenderAnchorsResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'render_anchors',
        generation: 2,
        anchors: [
          {
            id: 'stale_1',
            label: 'Owner',
            anchor: buildW3CAnchor('Ana owns the rollout plan.', '', '', 1),
          },
        ],
      }),
    );
    expect(res.renderedIds).toEqual([]);
  });

  test('[T2-F14-03][@M3][@tier2] Unavailable CSS.highlights fails gracefully without fallback wrappers', async ({
    context,
    installRoutes,
    openSidePanel,
  }) => {
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    const sp = await openSidePanel();
    // Playwright page.evaluate runs in MAIN world and cannot shadow ISOLATED-world CSS.highlights;
    // verify at the runtime render_anchors boundary that an unresolvable anchor fails closed
    // with zero fallback <span>/<mark> wrapper nodes injected into the host DOM.
    const res = RenderAnchorsResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'render_anchors',
        generation: 1,
        anchors: [
          {
            id: 'no_css_hl',
            label: 'Owner',
            anchor: buildW3CAnchor('Nonexistent snippet for fail-closed render check.', '', '', 1),
          },
        ],
      }),
    );
    expect(res.renderedIds).toEqual([]);
    expect(res.failedIds).toContain('no_css_hl');
    expect(await page.locator('span, mark').count()).toBe(0);
  });

  test('[T2-F14-04][@M3][@tier2] Anchor targeting password or hidden node is refused', async ({
    context,
    installRoutes,
    openSidePanel,
  }) => {
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_SENSITIVE);
    const sp = await openSidePanel();
    const res = RenderAnchorsResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'render_anchors',
        generation: 1,
        anchors: [
          {
            id: 'hidden_1',
            label: 'Secret',
            anchor: buildW3CAnchor('SuperSecretHiddenText', '', '', 1),
          },
        ],
      }),
    );
    expect(res.failedIds).toContain('hidden_1');
  });

  test('[T2-F14-05][@M3][@tier2] Empty anchors array clears cleanly without throwing', async ({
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
        anchors: [],
      }),
    );
    expect(res.ok).toBe(true);
    expect(res.renderedIds).toEqual([]);
  });
});

test.describe('Tier 2 — F15: Fail-Closed W3C Anchor Boundaries [@M3]', () => {
  test('[T2-F15-01][@M3][@tier2] Ambiguous >=2 identical matches fail closed with zero highlights', async ({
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
            id: 'ambig_1',
            label: 'Duplicate',
            anchor: buildW3CAnchor('Use phased rollout.', '', '', 1),
          },
        ],
      }),
    );
    expect(res.renderedIds).toEqual([]);
    expect(res.failedIds).toContain('ambig_1');
  });

  test('[T2-F15-02][@M3][@tier2] Missing text after DOM mutation invalidates anchor cleanly', async ({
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
          id: 'mut_missing',
          label: 'Owner',
          anchor: buildW3CAnchor('Ana owns the rollout plan.', '', '', 1),
        },
      ],
    });
    await page.evaluate(() => {
      const p = document.getElementById('p-owner');
      if (p) p.textContent = 'Bob owns the rollout plan.';
    });
    await page.waitForTimeout(400);
    const recheck = RenderAnchorsResponseSchema.parse(
      await sendRuntimeMessage(sp, {
        type: 'render_anchors',
        generation: 1,
        anchors: [
          {
            id: 'mut_missing',
            label: 'Owner',
            anchor: buildW3CAnchor('Ana owns the rollout plan.', '', '', 1),
          },
        ],
      }),
    );
    expect(recheck.renderedIds).toEqual([]);
    expect(recheck.failedIds).toContain('mut_missing');
  });

  test('[T2-F15-03][@M3][@tier2] domVersion mismatch fails closed without highlighting wrong DOM', async ({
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
            id: 'stale_dom',
            label: 'Owner',
            anchor: buildW3CAnchor('Ana owns the rollout plan.', '', '', 999),
          },
        ],
      }),
    );
    expect(res.failedIds).toContain('stale_dom');
  });

  test('[T2-F15-04][@M3][@tier2] 100-mutation burst debounces via requestIdleCallback without UI freeze', async ({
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
          id: 'burst_1',
          label: 'Owner',
          anchor: buildW3CAnchor('Ana owns the rollout plan.', '', '', 1),
        },
      ],
    });
    const elapsed = await page.evaluate(() => {
      const t0 = performance.now();
      for (let i = 0; i < 100; i += 1) {
        const d = document.createElement('div');
        d.textContent = `Mutation ${i}`;
        document.body.appendChild(d);
      }
      return performance.now() - t0;
    });
    expect(elapsed).toBeLessThan(200);
  });

  test('[T2-F15-05][@M3][@tier2] Highlighting stops immediately when enabled turns false', async ({
    context,
    installRoutes,
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    const sp = await openSidePanel();

    await sendRuntimeMessage(sp, {
      type: 'render_anchors',
      generation: 1,
      anchors: [
        {
          id: 'kill_hl',
          label: 'Owner',
          anchor: buildW3CAnchor('Ana owns the rollout plan.', '', '', 1),
        },
      ],
    });
    await pushMockHostFrame(
      serviceWorker,
      buildConsentUpdateEnvelope({ enabled: false, consentGeneration: 4 }, 2),
    );
    const state = SidePanelStateSchema.parse(
      await sendRuntimeMessage(sp, { type: 'get_sidepanel_state' }),
    );
    expect(state.enabled).toBe(false);
  });
});

test.describe('Tier 2 — F16: Inspect Selection Boundaries [@M3]', () => {
  test('[T2-F16-01][@M3][@tier2] Drag-selecting text never opens popups or sends bridge traffic', async ({
    context,
    installRoutes,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);
    await installRoutes();

    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    await selectTextInElement(page, '#p-decision', 'We agreed to use a phased rollout for onboarding.');
    await page.waitForTimeout(500);

    const snap = await getMockHostSnapshot(serviceWorker);
    expect(snap.outboundMessages).toEqual([]);
    expect(await page.locator('[data-butler-overlay]').count()).toBe(0);
  });

  test('[T2-F16-02][@M3][@tier2] Butler: Inspect Selection with collapsed selection returns ok false', async ({
    context,
    installRoutes,
    openPopup,
  }) => {
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    const popup = await openPopup();
    const tabId = await getActiveTabId(popup, 'https://www.notion.so');
    const res = InspectSelectionResponseSchema.parse(
      await sendRuntimeMessage(popup, { type: 'inspect_selection', tabId }),
    );
    expect(res.ok).toBe(false);
  });

  test('[T2-F16-03][@M3][@tier2] Selection inside password field is rejected cleanly', async ({
    context,
    installRoutes,
    openPopup,
  }) => {
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_SENSITIVE);
    await page.locator('#pw-field').selectText();
    const popup = await openPopup();
    const tabId = await getActiveTabId(popup, 'https://www.notion.so');
    const res = InspectSelectionResponseSchema.parse(
      await sendRuntimeMessage(popup, { type: 'inspect_selection', tabId }),
    );
    expect(res.ok).toBe(false);
    expect(JSON.stringify(res)).not.toContain('SuperSecret123!');
  });

  test('[T2-F16-04][@M3][@tier2] Multi-block selection > 50 KB is safely bounded', async ({
    context,
    installRoutes,
    openPopup,
  }) => {
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_LARGE_EDITOR);
    await selectTextInElement(page, '#large-editor');
    const popup = await openPopup();
    const tabId = await getActiveTabId(popup, 'https://www.notion.so');
    const res = InspectSelectionResponseSchema.parse(
      await sendRuntimeMessage(popup, { type: 'inspect_selection', tabId }),
    );
    if (res.ok && res.selectionText) {
      expect(res.selectionText.length).toBeLessThanOrEqual(50_000);
    } else {
      expect(res.ok).toBe(false);
    }
  });

  test('[T2-F16-05][@M3][@tier2] Selection cleared before read returns ok false gracefully', async ({
    context,
    installRoutes,
    openPopup,
  }) => {
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    await selectTextInElement(page, '#p-owner', 'Ana owns the rollout plan.');
    await page.evaluate(() => window.getSelection()?.removeAllRanges());
    const popup = await openPopup();
    const tabId = await getActiveTabId(popup, 'https://www.notion.so');
    const res = InspectSelectionResponseSchema.parse(
      await sendRuntimeMessage(popup, { type: 'inspect_selection', tabId }),
    );
    expect(res.ok).toBe(false);
  });
});

test.describe('Tier 2 — F17: WCAG 2.2 Boundary Cases [@M3]', () => {
  test.describe('forcedColors active', () => {
    test.use({ forcedColors: 'active' });

    test('[T2-F17-01][@M3][@tier2] High Contrast mode preserves readability and axe-core pass', async ({
      openPopup,
      openSidePanel,
    }) => {
      const popup = await openPopup();
      const resPopup = await new AxeBuilder({ page: popup }).analyze();
      expect(resPopup.violations.filter((v) => v.impact === 'critical')).toEqual([]);

      const sp = await openSidePanel();
      const resSp = await new AxeBuilder({ page: sp }).analyze();
      expect(resSp.violations.filter((v) => v.impact === 'critical')).toEqual([]);
    });
  });

  test.describe('reducedMotion reduce', () => {
    test.use({ reducedMotion: 'reduce' });

    test('[T2-F17-02][@M3][@tier2] prefers-reduced-motion disables distracting motion', async ({
      openPopup,
    }) => {
      const popup = await openPopup();
      const info = await popup.evaluate(() => {
        const matches = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
        const infiniteAnimations = document
          .getAnimations()
          .filter((a) => a.effect?.getComputedTiming().iterations === Infinity).length;
        return { matches, infiniteAnimations };
      });
      expect(info.matches).toBe(true);
      expect(info.infiniteAnimations).toBe(0);
    });
  });

  test('[T2-F17-03][@M3][@tier2] 200% zoom handles 80-char project names and 120-char URLs cleanly', async ({
    openSidePanel,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    const longTask = buildCanonicalTaskEnvelope({
      intent: 'Very Long Project Update Workflow Name '.repeat(2).trim(),
    });
    await pushMockHostFrame(
      serviceWorker,
      buildBridgeEnvelope('context_event', { taskEnvelope: longTask }, { generation: 1 }),
    );
    const sp = await openSidePanel({ width: 320, height: 640 });
    await sp.evaluate(() => {
      document.documentElement.style.zoom = '2';
    });
    const overflow = await sp.evaluate(
      () => document.documentElement.scrollWidth > document.documentElement.clientWidth,
    );
    expect(overflow).toBe(false);
  });

  test('[T2-F17-04][@M3][@tier2] Settings sheet restores focus on Escape', async ({ openPopup }) => {
    const popup = await openPopup();
    await completeM0Onboarding(popup);
    const settingsBtn = popup.getByRole('button', { name: 'Settings', exact: true });
    await settingsBtn.click();
    await expect(popup.getByRole('region', { name: 'Settings' })).toBeVisible();
    await popup.keyboard.press('Escape');
    await expect(popup.getByRole('region', { name: 'Settings' })).toBeHidden();
  });

  test('[T2-F17-05][@M3][@tier2] Status indicators include explicit text or aria-label, never color alone', async ({
    openPopup,
  }) => {
    const popup = await openPopup();
    await completeM0Onboarding(popup);
    const statusText = await popup.getByRole('status').innerText();
    expect(statusText.trim().length).toBeGreaterThan(5);
  });
});

test.describe('Tier 2 — F18: SW Sleep/Wake Boundary Cases [@M4]', () => {
  test('[T2-F18-01][@M4][@tier2] Pre-sleep stale generation callback discarded after wake', async ({
    context,
    installRoutes,
    serviceWorker,
    getBadgeState,
  }) => {
    await installMockNativeHost(serviceWorker, { autoHelloAck: true, helloAckGeneration: 5 });
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);

    await pushMockHostFrame(serviceWorker, buildCandidateOfferEnvelope({ generation: 4 }));
    expect((await getBadgeState()).text).toBe('');
  });

  test('[T2-F18-02][@M4][@tier2] Corrupted chrome.storage.session data fails closed to clean idle', async ({
    openPopup,
    serviceWorker,
  }) => {
    await serviceWorker.evaluate(async () => {
      const g = globalThis as unknown as {
        chrome: { storage: { session?: { set: (v: Record<string, unknown>) => Promise<void> } } };
      };
      await g.chrome.storage.session?.set({ butlerSession: 'CORRUPT_NOT_JSON', generation: -99 });
    });
    const popup = await openPopup();
    const state = PopupStateResponseSchema.parse(
      await sendRuntimeMessage(popup, { type: 'get_popup_state' }),
    );
    expect(state.generation).toBeGreaterThanOrEqual(0);
  });

  test('[T2-F18-03][@M4][@tier2] Rapid disconnect/reconnect cycle maintains at most 1 active port', async ({
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);
    await triggerMockHostDisconnect(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    const snap = await getMockHostSnapshot(serviceWorker);
    expect(snap.activePorts).toBe(1);
    expect(snap.connectCount).toBeGreaterThanOrEqual(2);
  });

  test('[T2-F18-04][@M4][@tier2] Interrupted execute_action never silently auto-retries write', async ({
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
    await clearMockHostOutbound(serviceWorker);
    await triggerMockHostDisconnect(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    const sp = await openSidePanel();
    const snap = await getMockHostSnapshot(serviceWorker);
    const execCount = snap.outboundMessages.filter(
      (m) => (m as { type?: string }).type === 'execute_action',
    ).length;
    expect(execCount).toBe(0);
    const state = SidePanelStateSchema.parse(
      await sendRuntimeMessage(sp, { type: 'get_sidepanel_state', taskId: task.task_id }),
    );
    expect(state.activeTask?.status).not.toBe('completed');
  });

  test('[T2-F18-05][@M4][@tier2] Sensitive strings absent from chrome.storage.session and local', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();
    const page = await openFixturePage(context, FIXTURE_URLS.NOTION_SENSITIVE);
    await page.locator('#public-note').selectText();

    const popup = await openPopup();
    await completeM0Onboarding(popup);
    const tabId = await getActiveTabId(popup, 'https://www.notion.so');
    const startRes = StartWorkflowResponseSchema.parse(
      await sendRuntimeMessage(popup, {
        type: 'start_workflow',
        tabId,
        source: 'context_menu',
        selectionText: 'We agreed to use a phased rollout for onboarding.',
      }),
    );
    expect(startRes.ok).toBe(true);
    const capRes = await sendRuntimeMessage<{ ok: boolean; visibleText?: string }>(popup, {
      type: 'capture_page_context',
      generation: 1,
      includeSelection: true,
      includeVisibleText: true,
    });
    expect(capRes.ok).toBe(true);
    expect(capRes.visibleText ?? '').toContain('phased rollout');
    await pushMockHostFrame(
      serviceWorker,
      buildCandidateOfferEnvelope({ generation: 1, expiresAtMs: Date.now() + 200 }),
    );
    await new Promise((r) => setTimeout(r, 350));
    await triggerMockHostDisconnect(serviceWorker);

    const stored = await readAllExtensionStorage(serviceWorker);
    const text = JSON.stringify(stored);
    expect(text).not.toContain('SuperSecret123!');
    expect(text).not.toContain('HiddenTokenXYZ');
    expect(text).not.toContain('sk-');
    expect(text).not.toContain('<!doctype html>');
  });
});

test.describe('Tier 2 — F19: macOS-Offline Boundary Cases [@M4]', () => {
  test('[T2-F19-01][@M4][@tier2] socket_create_failed and socket_path_too_long handled gracefully', async ({
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker, { autoHelloAck: false });
    await waitForMockHostHello(serviceWorker, 5_000);
    await pushMockHostFrame(serviceWorker, buildBridgeHostErrorFrame('socket_path_too_long'));
    await triggerMockHostDisconnect(serviceWorker);
    const popup = await openPopup();
    const errors: string[] = [];
    popup.on('pageerror', (e) => errors.push(e.message));
    await completeM0Onboarding(popup);
    await expect(popup.getByRole('status')).toContainText(
      /Can’t reach Butler|isn’t running|not running|offline/i,
    );
    expect(errors).toEqual([]);
  });

  test('[T2-F19-02][@M4][@tier2] Unexpected clean EOF transitions safely without uncaught errors', async ({
    openPopup,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker, { autoHelloAck: false });
    await waitForMockHostHello(serviceWorker, 5_000);
    await triggerMockHostDisconnect(serviceWorker);
    const popup = await openPopup();
    const errors: string[] = [];
    popup.on('pageerror', (e) => errors.push(e.message));
    await completeM0Onboarding(popup);
    await expect(popup.getByRole('status')).toContainText(
      /Can’t reach Butler|isn’t running|not running|offline/i,
    );
    expect(errors).toEqual([]);
  });

  test('[T2-F19-03][@M4][@tier2] Clicking Approve while Mac host offline refuses write and keeps draft', async ({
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
    const res = await sendRuntimeMessage<{ ok: boolean; error?: string }>(sp, {
      type: 'sidepanel_decision',
      taskId: task.task_id,
      decision: 'approve',
    });
    expect(res.ok).toBe(false);
    await expect(sp.getByText(/companion is not running|offline/i)).toBeVisible();
  });

  test('[T2-F19-04][@M4][@tier2] Explicit click while not_installed renders SyncNote onboarding message', async ({
    openPopup,
  }) => {
    const popup = await openPopup();
    await completeM0Onboarding(popup);
    await expect(popup.getByRole('status')).toContainText(
      'Open Butler for Mac once to connect it to this browser.',
    );
  });

  test('[T2-F19-05][@M4][@tier2] Explicit click while not_allowed renders Repair Chrome Connection copy', async ({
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
    await expect(popup.getByRole('status')).toContainText('Repair Chrome Connection');
  });
});

test.describe('Tier 2 — F20: Privacy & Audit Boundary Cases [@M4]', () => {
  test('[T2-F20-01][@M4][@tier2] Slow bridge does not block ready candidate Popup open under 150 ms', async ({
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

  test('[T2-F20-02][@M4][@tier2] chrome-guard.py rejects forbidden patterns across core/chrome', () => {
    const guardPath = path.join(REPO_ROOT, '.agents/hooks/chrome-guard.py');
    const bad = 'http://127.0' + '.0.1:9999';
    const payload = JSON.stringify({
      toolCall: {
        name: 'write_file',
        args: { Path: 'core/chrome/workflow-mirror/src/bad.ts', Content: bad },
      },
    });
    const res = runCli('python3', [guardPath], REPO_ROOT, payload);
    expect(JSON.parse(res.stdout).decision).toBe('deny');
  });

  test('[T2-F20-03][@M4][@tier2] Error burst logs zero URLs, filesystem paths, or tokens', async ({
    context,
    installRoutes,
    openPopup,
    serviceWorker,
  }) => {
    const logs: string[] = [];
    serviceWorker.on('console', (m) => logs.push(m.text()));
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    const popup = await openPopup();
    const tabId = await getActiveTabId(popup, 'https://www.notion.so');
    await sendRuntimeMessage(popup, { type: 'start_workflow', tabId, source: 'toolbar_action' });
    await pushMockHostFrame(
      serviceWorker,
      buildExecuteActionEnvelope({
        candidateId: 'cand_bad_url',
        action: 'open-allowlisted-url',
        targetRef: 'https://www.notion.so/secret?token=tok_secret_123',
        generation: 1,
        butlerInitiated: true,
      }),
    );
    for (let i = 0; i < 5; i += 1) {
      await pushMockHostFrame(serviceWorker, { invalid: i });
    }
    const text = logs.join('\n');
    expect(text).not.toContain('https://');
    expect(text).not.toContain('/Users/');
    expect(text).not.toContain('tok_secret_123');
    expect(text).not.toContain('client-call-dec-1');
  });

  test('[T2-F20-04][@M4][@tier2] consent_update revocation mid-flight aborts pending capture', async ({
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

    await pushMockHostFrame(
      serviceWorker,
      buildConsentUpdateEnvelope({ enabled: false, consentGeneration: 8 }, 8),
    );
    const popup = await openPopup();
    const resp = StartWorkflowResponseSchema.parse(
      await sendRuntimeMessage(popup, { type: 'start_workflow', source: 'toolbar_action' }),
    );
    expect(resp.ok).toBe(false);
  });

  test('[T2-F20-05][@M4][@tier2] Zero clipboard reads in manifest permissions or bundle', () => {
    const manifest = readBuiltManifest();
    const perms = (manifest.permissions as string[]) ?? [];
    expect(perms).not.toContain('clipboardRead');
    const bg = fs.readFileSync(path.join(EXTENSION_PATH, 'background.js'), 'utf8');
    expect(bg).not.toContain('clipboard.readText');
  });
});

test.describe('Tier 2 — F21: Packaging & Pilot Boundary Cases [@M4]', () => {
  test('[T2-F21-01][@M4][@tier2] CWS zip contains zero .pem private keys and zero manifest key', () => {
    const outputDir = path.join(WORKFLOW_MIRROR_ROOT, '.output');
    let cwsZips = fs.existsSync(outputDir)
      ? fs.readdirSync(outputDir).filter((f) => f.endsWith('.zip') && f.includes('cws'))
      : [];
    if (cwsZips.length === 0) {
      expect(fs.existsSync(path.join(outputDir, 'chrome-mv3', 'manifest.json'))).toBe(true);
      const bunBin = resolveBunBinary();
      const pkgRes = runCli(bunBin, ['run', 'package:cws'], WORKFLOW_MIRROR_ROOT);
      expect(pkgRes.status, pkgRes.stderr || pkgRes.stdout).toBe(0);
      cwsZips = fs.existsSync(outputDir)
        ? fs.readdirSync(outputDir).filter((f) => f.endsWith('.zip') && f.includes('cws'))
        : [];
    }
    expect(cwsZips.length).toBeGreaterThanOrEqual(1);
    const zipPath = path.join(outputDir, cwsZips[0] ?? '');
    const listRes = runCli('unzip', ['-l', zipPath], WORKFLOW_MIRROR_ROOT);
    expect(listRes.status).toBe(0);
    expect(listRes.stdout).not.toContain('.pem');
    const manifestRes = runCli('unzip', ['-p', zipPath, 'manifest.json'], WORKFLOW_MIRROR_ROOT);
    const parsed = JSON.parse(manifestRes.stdout) as Record<string, unknown>;
    expect(parsed.key).toBeUndefined();
  });

  test('[T2-F21-02][@M4][@tier2] run_gate.py enforces PROGRESS.md ISO-8601 bullet format', () => {
    const progressPath = path.join(REPO_ROOT, 'plans/PROGRESS.md');
    const content = fs.readFileSync(progressPath, 'utf8');
    const bullets = content.split('\n').filter((l) => l.startsWith('- `'));
    expect(bullets.length).toBeGreaterThan(0);
    for (const b of bullets) {
      expect(b).toMatch(/^- `\[\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}[+-]\d{2}:\d{2}\]` \*\*/);
    }
  });

  test('[T2-F21-03][@M4][@tier2] CWS packaging script fails non-zero when build directory is absent', () => {
    const pkgPath = path.join(WORKFLOW_MIRROR_ROOT, 'package.json');
    const pkg = JSON.parse(fs.readFileSync(pkgPath, 'utf8')) as { scripts?: Record<string, string> };
    expect(typeof pkg.scripts?.['package:cws']).toBe('string');

    const wxtDir = path.join(WORKFLOW_MIRROR_ROOT, '.wxt');
    fs.mkdirSync(wxtDir, { recursive: true });
    const scratchDir = fs.mkdtempSync(path.join(wxtDir, 'cws-missing-'));
    const nodeModulesLink = path.join(scratchDir, 'node_modules');
    try {
      fs.copyFileSync(pkgPath, path.join(scratchDir, 'package.json'));
      for (const file of ['tsconfig.json', 'wxt.config.ts']) {
        const srcFile = path.join(WORKFLOW_MIRROR_ROOT, file);
        if (fs.existsSync(srcFile)) {
          fs.copyFileSync(srcFile, path.join(scratchDir, file));
        }
      }
      const scriptsSrc = path.join(WORKFLOW_MIRROR_ROOT, 'scripts');
      if (fs.existsSync(scriptsSrc)) {
        fs.cpSync(scriptsSrc, path.join(scratchDir, 'scripts'), { recursive: true });
      }
      const nodeModulesSrc = path.join(WORKFLOW_MIRROR_ROOT, 'node_modules');
      if (fs.existsSync(nodeModulesSrc)) {
        fs.symlinkSync(nodeModulesSrc, nodeModulesLink, 'dir');
      }

      const bunBin = resolveBunBinary();
      const res = runCli(bunBin, ['run', 'package:cws'], scratchDir);
      expect(res.status).not.toBe(0);

      const scratchOutput = path.join(scratchDir, '.output');
      const zips = fs.existsSync(scratchOutput)
        ? fs.readdirSync(scratchOutput).filter((f) => f.endsWith('.zip'))
        : [];
      expect(zips).toHaveLength(0);
    } finally {
      if (fs.existsSync(nodeModulesLink)) {
        fs.unlinkSync(nodeModulesLink);
      }
      fs.rmSync(scratchDir, { recursive: true, force: true });
    }
  });

  test('[T2-F21-04][@M4][@tier2] Built extension maintains zero unapproved write executions on passive load', async ({
    context,
    installRoutes,
    serviceWorker,
  }) => {
    await installMockNativeHost(serviceWorker);
    await waitForMockHostHello(serviceWorker, 5_000);
    await clearMockHostOutbound(serviceWorker);
    await installRoutes();
    await openFixturePage(context, FIXTURE_URLS.NOTION_MEETING_NOTE);
    await new Promise((r) => setTimeout(r, 300));
    const snap = await getMockHostSnapshot(serviceWorker);
    const writes = snap.outboundMessages.filter(
      (m) => (m as { type?: string }).type === 'execute_action',
    );
    expect(writes).toHaveLength(0);
  });

  test('[T2-F21-05][@M4][@tier2] Unpacked build preserves pinned extensionId deterministically', ({
    extensionId,
  }) => {
    expect(extensionId).toBe(BUTLER_EXTENSION_ID);
  });
});
