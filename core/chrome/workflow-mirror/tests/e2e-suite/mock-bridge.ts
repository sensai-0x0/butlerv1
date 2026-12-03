import type { Worker } from '@playwright/test';
import {
  BridgeEnvelopeSchema,
  BridgeHostErrorFrameSchema,
  CandidateOfferPayloadSchema,
  MacHostUnavailableFrameSchema,
  NATIVE_HOST_NAME,
  type BridgeEnvelope,
  type BridgeHostErrorFrame,
  type BridgeMessageType,
  type CandidateOfferPayload,
  type MacHostUnavailableFrame,
} from '../../src/contracts/bridge';
import { W3CAnchorSchema, type W3CAnchor } from '../../src/contracts/anchor';
import { ProjectsRecordSchema, type ProjectsRecord } from '../../src/contracts/records';
import { TaskEnvelopeSchema, type TaskEnvelope } from '../../src/contracts/workflow';
import { FIXTURE_URLS } from './fixtures-html';

export const MAX_NATIVE_MESSAGE_BYTES = 1024 * 1024;

/**
 * Encodes a payload using Chrome Native Messaging framing:
 * 4-byte little-endian uint32 byte length followed by UTF-8 JSON.
 */
export function encodeNativeMessage(payload: unknown): Buffer {
  const json = JSON.stringify(payload);
  const body = Buffer.from(json, 'utf8');
  if (body.byteLength > MAX_NATIVE_MESSAGE_BYTES) {
    throw new Error(`Native message exceeds 1 MiB limit (${body.byteLength} bytes)`);
  }
  const header = Buffer.alloc(4);
  header.writeUInt32LE(body.byteLength, 0);
  return Buffer.concat([header, body]);
}

/** Decodes one or more 4-byte LE length-prefixed JSON messages from a stream buffer. */
export function decodeNativeMessages(buffer: Buffer): unknown[] {
  const messages: unknown[] = [];
  let offset = 0;
  while (offset < buffer.byteLength) {
    if (offset + 4 > buffer.byteLength) {
      throw new Error('Truncated 4-byte native messaging length header');
    }
    const len = buffer.readUInt32LE(offset);
    offset += 4;
    if (len > MAX_NATIVE_MESSAGE_BYTES) {
      throw new Error(`Frame length ${len} exceeds 1 MiB limit`);
    }
    if (offset + len > buffer.byteLength) {
      throw new Error(`Truncated native messaging frame body: expected ${len} bytes`);
    }
    const raw = buffer.subarray(offset, offset + len).toString('utf8');
    offset += len;
    messages.push(JSON.parse(raw) as unknown);
  }
  return messages;
}

export function buildBridgeEnvelope(
  type: BridgeMessageType,
  payload: Record<string, unknown>,
  options: Readonly<{
    sourceClient?: 'chrome' | 'vscode' | 'macos';
    generation?: number;
    sentAtMs?: number;
    msgId?: string;
    butlerInitiated?: boolean;
  }> = {},
): BridgeEnvelope {
  return BridgeEnvelopeSchema.parse({
    protocolVersion: 1,
    msgId: options.msgId ?? `msg_${crypto.randomUUID()}`,
    sourceClient: options.sourceClient ?? 'macos',
    generation: options.generation ?? 1,
    sentAtMs: options.sentAtMs ?? Date.now(),
    type,
    ...(options.butlerInitiated === undefined ? {} : { butlerInitiated: options.butlerInitiated }),
    payload,
  });
}

export function buildMacHostUnavailableFrame(): MacHostUnavailableFrame {
  return MacHostUnavailableFrameSchema.parse({
    protocolVersion: 1,
    status: 'mac_host_unavailable',
  });
}

export function buildBridgeHostErrorFrame(
  status: 'mac_host_unavailable' | 'socket_create_failed' | 'socket_path_too_long',
): BridgeHostErrorFrame {
  return BridgeHostErrorFrameSchema.parse({
    protocolVersion: 1,
    status,
  });
}

export function buildHelloAckEnvelope(
  overrides: Readonly<{
    enabled?: boolean;
    learningEnabled?: boolean;
    consentGeneration?: number;
    generation?: number;
  }> = {},
): BridgeEnvelope {
  return buildBridgeEnvelope(
    'hello_ack',
    {
      enabled: overrides.enabled ?? true,
      learningEnabled: overrides.learningEnabled ?? false,
      consentGeneration: overrides.consentGeneration ?? 1,
    },
    { sourceClient: 'macos', generation: overrides.generation ?? 1 },
  );
}

export function buildFlattenedCandidateOfferPayload(
  overrides: Readonly<{
    candidateId?: string;
    targetSummary?: string;
    targetKind?: 'workflow' | 'existing_file' | 'browser_tab' | 'database_record' | 'note';
    targetRef?: string;
    reason?: string;
    expiresAtMs?: number;
    allowedAction?: 'open-existing-file' | 'open-workflow-console' | 'focus-tab' | 'open-allowlisted-url' | 'stage-draft';
  }> = {},
): CandidateOfferPayload {
  return CandidateOfferPayloadSchema.parse({
    candidateId: overrides.candidateId ?? 'cand_dec1_meeting',
    targetSummary: overrides.targetSummary ?? 'Open in Workflow Mirror · Meeting note -> Project update',
    targetKind: overrides.targetKind ?? 'workflow',
    targetRef: overrides.targetRef ?? FIXTURE_URLS.NOTION_PROJECTS_DB,
    reason: overrides.reason ?? 'Meeting note matches Projects workflow (Client call — December 1)',
    expiresAtMs: overrides.expiresAtMs ?? Date.now() + 120_000,
    allowedAction: overrides.allowedAction ?? 'open-workflow-console',
  });
}

export function buildCandidateOfferEnvelope(
  overrides: Readonly<{
    generation?: number;
    candidateId?: string;
    targetSummary?: string;
    targetKind?: 'workflow' | 'existing_file' | 'browser_tab' | 'database_record' | 'note';
    targetRef?: string;
    reason?: string;
    expiresAtMs?: number;
    allowedAction?: 'open-existing-file' | 'open-workflow-console' | 'focus-tab' | 'open-allowlisted-url' | 'stage-draft';
  }> = {},
): BridgeEnvelope {
  const payload = buildFlattenedCandidateOfferPayload(overrides);
  return buildBridgeEnvelope('candidate_offer', payload as Record<string, unknown>, {
    sourceClient: 'macos',
    generation: overrides.generation ?? 1,
  });
}

export function buildCandidateClearEnvelope(
  reason = 'context_changed',
  options: Readonly<{ candidateId?: string; generation?: number }> = {},
): BridgeEnvelope {
  return buildBridgeEnvelope(
    'candidate_clear',
    {
      reason,
      ...(options.candidateId ? { candidateId: options.candidateId } : {}),
      ...(options.generation === undefined ? {} : { generation: options.generation }),
    },
    { sourceClient: 'macos', generation: options.generation ?? 1 },
  );
}

export function buildConsentUpdateEnvelope(
  payload: Readonly<{
    enabled?: boolean;
    learningEnabled?: boolean;
    consentGeneration?: number;
  }>,
  generation = 1,
): BridgeEnvelope {
  return buildBridgeEnvelope('consent_update', { ...payload }, {
    sourceClient: 'macos',
    generation,
  });
}

export function buildExecuteActionEnvelope(
  payload: Readonly<{
    candidateId: string;
    action?: 'open-existing-file' | 'open-workflow-console' | 'focus-tab' | 'open-allowlisted-url' | 'stage-draft';
    targetRef?: string;
    generation?: number;
    tabId?: number;
    draftContent?: string;
    butlerInitiated?: boolean;
  }>,
): BridgeEnvelope {
  return buildBridgeEnvelope(
    'execute_action',
    { ...payload },
    {
      sourceClient: 'macos',
      generation: payload.generation ?? 1,
      butlerInitiated: payload.butlerInitiated ?? true,
    },
  );
}

export function buildCanonicalProjectsRecord(
  overrides: Partial<ProjectsRecord> = {},
): ProjectsRecord {
  return ProjectsRecordSchema.parse({
    record_id: 'proj_q3_onboarding',
    Project: 'Q3 customer onboarding',
    Status: 'In progress',
    Owner: 'Ana',
    'Due date': '2026-12-15',
    Decisions: 'Use phased rollout',
    Risks: 'Vendor API access pending',
    'Action items': [
      'Prepare phased rollout plan',
      'Follow up on vendor API access',
      'Schedule follow-up meeting',
    ],
    'Source note': FIXTURE_URLS.NOTION_MEETING_NOTE,
    'Last updated': '2026-12-01T10:30:00+00:00',
    ...overrides,
  });
}

export function buildW3CAnchor(
  exact: string,
  prefix = '',
  suffix = '',
  domVersion = 1,
): W3CAnchor {
  return W3CAnchorSchema.parse({
    domVersion,
    exact,
    prefix,
    suffix,
  });
}

export function buildCanonicalTaskEnvelope(
  overrides: Partial<TaskEnvelope> = {},
): TaskEnvelope {
  const nowIso = '2026-12-01T10:30:00+00:00';
  return TaskEnvelopeSchema.parse({
    task_id: 'task_dec1_onboarding',
    schema_version: '1.0.0',
    intent: 'Meeting note to project update',
    origin: {
      surface: 'chrome',
      app: 'notion',
      document_id: 'client-call-dec-1',
      url: FIXTURE_URLS.NOTION_MEETING_NOTE,
      selection_range: [0, 214],
    },
    inputs: [
      {
        input_id: 'in_meeting_note',
        type: 'text',
        source: FIXTURE_URLS.NOTION_MEETING_NOTE,
        content_ref: 'client-call-dec-1',
        permissions: ['activeTab'],
      },
    ],
    context: {
      project_ref: 'proj_q3_onboarding',
      related_notes: ['Client call — December 1'],
    },
    workflow_id: 'wf_meeting_to_project_update',
    plan: [
      {
        step_id: 'step_extract',
        tool: 'llm.extract_structured',
        purpose: 'Extract decisions, owner, due date, risks, and action items',
        depends_on: [],
        inputs: ['in_meeting_note'],
        outputs: ['extracted_facts'],
        preconditions: [],
        risk_level: 'read',
        approval_required: false,
        retry_policy: { max_attempts: 1, backoff_ms: 0 },
        on_failure: 'abort',
        status: 'completed',
      },
      {
        step_id: 'step_schema',
        tool: 'database.describe_schema',
        purpose: 'Inspect live Projects database schema before mapping fields',
        depends_on: ['step_extract'],
        inputs: ['project_ref'],
        outputs: ['db_schema'],
        preconditions: ['connector_configured'],
        risk_level: 'read',
        approval_required: false,
        retry_policy: { max_attempts: 2, backoff_ms: 250 },
        on_failure: 'abort',
        status: 'completed',
      },
      {
        step_id: 'step_update_db',
        tool: 'database.update_page_properties',
        purpose: 'Update Q3 customer onboarding record in Projects database',
        depends_on: ['step_schema'],
        inputs: ['extracted_facts', 'db_schema'],
        outputs: ['updated_record'],
        preconditions: ['schema_validated', 'user_approved'],
        risk_level: 'high_risk_write',
        approval_required: true,
        retry_policy: { max_attempts: 1, backoff_ms: 0 },
        on_failure: 'ask_user',
        status: 'awaiting_approval',
      },
      {
        step_id: 'step_create_issue',
        tool: 'linear.create_issue',
        purpose: 'Create follow-up task in Linear for vendor API access',
        depends_on: ['step_update_db'],
        inputs: ['extracted_facts'],
        outputs: ['linear_issue'],
        preconditions: ['user_approved'],
        risk_level: 'high_risk_write',
        approval_required: true,
        retry_policy: { max_attempts: 1, backoff_ms: 0 },
        on_failure: 'ask_user',
        status: 'awaiting_approval',
      },
    ],
    status: 'awaiting_approval',
    artifacts: [
      {
        artifact_id: 'art_projects_record',
        kind: 'projects_record_diff',
        content: buildCanonicalProjectsRecord(),
        source_refs: [
          { label: 'Decision', quote: 'We agreed to use a phased rollout for onboarding.' },
          { label: 'Owner', quote: 'Ana owns the rollout plan.' },
          { label: 'Risk', quote: 'The vendor API access is still pending.' },
          { label: 'Due date', quote: 'Next milestone is December 15.' },
        ],
      },
    ],
    tool_calls: [],
    approvals: [
      {
        approval_id: 'appr_update_db',
        step_id: 'step_update_db',
        status: 'pending',
        decided_at: null,
        scope_note: 'Update Projects record Q3 customer onboarding',
      },
      {
        approval_id: 'appr_create_issue',
        step_id: 'step_create_issue',
        status: 'pending',
        decided_at: null,
        scope_note: 'Create Linear follow-up issue',
      },
    ],
    audit: [
      {
        event_id: 'aud_1',
        timestamp: nowIso,
        event_type: 'context_captured',
        actor: 'user',
        summary: 'Explicitly captured Client call — December 1',
      },
    ],
    ...overrides,
  });
}

export type MockHostOptions = Readonly<{
  autoHelloAck?: boolean;
  helloAckEnabled?: boolean;
  helloAckLearningEnabled?: boolean;
  helloAckConsentGeneration?: number;
  helloAckGeneration?: number;
  throwOnConnectMessage?: string;
  emitMacUnavailableOnConnect?: boolean;
}>;

export type MockHostSnapshot = Readonly<{
  connectCount: number;
  disconnectCount: number;
  activePorts: number;
  outboundMessages: readonly unknown[];
  hostNames: readonly string[];
}>;

type SwMockPort = {
  name: string;
  onMessage: { addListener: (fn: (msg: unknown) => void) => void; removeListener: (fn: (msg: unknown) => void) => void };
  onDisconnect: { addListener: (fn: () => void) => void; removeListener: (fn: () => void) => void };
  postMessage: (msg: unknown) => void;
  disconnect: () => void;
  _emitMessage: (msg: unknown) => void;
  _emitDisconnect: () => void;
};

type SwMockRegistry = {
  connectCount: number;
  disconnectCount: number;
  outboundMessages: unknown[];
  hostNames: string[];
  ports: SwMockPort[];
  options: MockHostOptions;
};

/**
 * Installs a controllable mock for `chrome.runtime.connectNative` inside the MV3 Service Worker.
 * Uses direct assignment with `Object.defineProperty` fallback.
 */
export async function installMockNativeHost(
  worker: Worker,
  options: MockHostOptions = {},
): Promise<void> {
  await worker.evaluate((opts) => {
    const g = globalThis as unknown as {
      __butlerMockNativeHost?: SwMockRegistry;
      chrome: {
        runtime: {
          connectNative: (application: string) => unknown;
        };
      };
    };

    const registry: SwMockRegistry = {
      connectCount: 0,
      disconnectCount: 0,
      outboundMessages: [],
      hostNames: [],
      ports: [],
      options: opts,
    };
    g.__butlerMockNativeHost = registry;

    const fakeConnectNative = (application: string): SwMockPort => {
      registry.connectCount += 1;
      registry.hostNames.push(application);

      if (registry.options.throwOnConnectMessage) {
        throw new Error(registry.options.throwOnConnectMessage);
      }

      const msgListeners = new Set<(msg: unknown) => void>();
      const discListeners = new Set<() => void>();
      let disconnected = false;

      const port: SwMockPort = {
        name: application,
        onMessage: {
          addListener: (fn) => {
            msgListeners.add(fn);
          },
          removeListener: (fn) => {
            msgListeners.delete(fn);
          },
        },
        onDisconnect: {
          addListener: (fn) => {
            discListeners.add(fn);
          },
          removeListener: (fn) => {
            discListeners.delete(fn);
          },
        },
        postMessage: (msg) => {
          if (disconnected) {
            throw new Error('Attempting to use a disconnected port object');
          }
          registry.outboundMessages.push(msg);
          const candidate = msg as { type?: string };
          if (candidate?.type === 'hello') {
            if (registry.options.emitMacUnavailableOnConnect) {
              queueMicrotask(() => {
                port._emitMessage({ protocolVersion: 1, status: 'mac_host_unavailable' });
                port._emitMessage({
                  protocolVersion: 1,
                  msgId: `host_status_${Date.now()}`,
                  sourceClient: 'macos',
                  generation: 0,
                  sentAtMs: Date.now(),
                  type: 'host_status',
                  payload: { status: 'mac_not_running' },
                });
                port._emitDisconnect();
              });
            } else if (registry.options.autoHelloAck !== false) {
              queueMicrotask(() => {
                port._emitMessage({
                  protocolVersion: 1,
                  msgId: `hello_ack_${Date.now()}`,
                  sourceClient: 'macos',
                  generation: registry.options.helloAckGeneration ?? 1,
                  sentAtMs: Date.now(),
                  type: 'hello_ack',
                  payload: {
                    enabled: registry.options.helloAckEnabled ?? true,
                    learningEnabled: registry.options.helloAckLearningEnabled ?? false,
                    consentGeneration: registry.options.helloAckConsentGeneration ?? 1,
                  },
                });
              });
            }
          }
        },
        disconnect: () => {
          if (disconnected) return;
          disconnected = true;
          registry.disconnectCount += 1;
          const idx = registry.ports.indexOf(port);
          if (idx >= 0) registry.ports.splice(idx, 1);
        },
        _emitMessage: (msg) => {
          if (disconnected) return;
          for (const fn of msgListeners) fn(msg);
        },
        _emitDisconnect: () => {
          if (disconnected) return;
          disconnected = true;
          registry.disconnectCount += 1;
          const idx = registry.ports.indexOf(port);
          if (idx >= 0) registry.ports.splice(idx, 1);
          for (const fn of discListeners) fn();
        },
      };

      registry.ports.push(port);
      return port;
    };

    try {
      g.chrome.runtime.connectNative = fakeConnectNative;
    } catch {
      Object.defineProperty(g.chrome.runtime, 'connectNative', {
        configurable: true,
        writable: true,
        value: fakeConnectNative,
      });
    }
  }, options);
}

/**
 * Waits until the extension's BridgeClient reconnects to the patched `connectNative`
 * and sends at least one `hello` envelope.
 */
export async function waitForMockHostHello(worker: Worker, timeoutMs = 5_000): Promise<MockHostSnapshot> {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    const snap = await getMockHostSnapshot(worker);
    const hasHello = snap.outboundMessages.some(
      (m) => typeof m === 'object' && m !== null && (m as { type?: unknown }).type === 'hello',
    );
    if (snap.connectCount > 0 && hasHello) {
      return snap;
    }
    await new Promise((r) => setTimeout(r, 100));
  }
  const last = await getMockHostSnapshot(worker);
  throw new Error(
    `Timed out waiting for hello on mock native host (${NATIVE_HOST_NAME}); connectCount=${last.connectCount}`,
  );
}

export async function pushMockHostFrame(worker: Worker, frame: unknown): Promise<void> {
  await worker.evaluate((msg) => {
    const g = globalThis as unknown as { __butlerMockNativeHost?: SwMockRegistry };
    const port = g.__butlerMockNativeHost?.ports.at(-1);
    if (!port) throw new Error('No active mock native host port');
    port._emitMessage(msg);
  }, frame);
}

export async function triggerMockHostDisconnect(worker: Worker): Promise<void> {
  await worker.evaluate(() => {
    const g = globalThis as unknown as { __butlerMockNativeHost?: SwMockRegistry };
    const port = g.__butlerMockNativeHost?.ports.at(-1);
    if (!port) return;
    port._emitDisconnect();
  });
}

export async function getMockHostSnapshot(worker: Worker): Promise<MockHostSnapshot> {
  return worker.evaluate(() => {
    const g = globalThis as unknown as { __butlerMockNativeHost?: SwMockRegistry };
    const reg = g.__butlerMockNativeHost;
    if (!reg) {
      return {
        connectCount: 0,
        disconnectCount: 0,
        activePorts: 0,
        outboundMessages: [],
        hostNames: [],
      };
    }
    return {
      connectCount: reg.connectCount,
      disconnectCount: reg.disconnectCount,
      activePorts: reg.ports.length,
      outboundMessages: [...reg.outboundMessages],
      hostNames: [...reg.hostNames],
    };
  });
}

export async function clearMockHostOutbound(worker: Worker): Promise<void> {
  await worker.evaluate(() => {
    const g = globalThis as unknown as { __butlerMockNativeHost?: SwMockRegistry };
    if (g.__butlerMockNativeHost) {
      g.__butlerMockNativeHost.outboundMessages = [];
    }
  });
}
