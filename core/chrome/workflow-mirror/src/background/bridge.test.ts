import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { BridgeEnvelope, BridgeMessageType, BridgePayloadByType } from '@/contracts/bridge';
import type { BridgeOfflineReason, BridgeStatus } from '@/contracts/messages';

type Listener<T extends unknown[]> = (...args: T) => void;

/** Controllable stand-in for chrome.runtime.Port returned by connectNative. */
class FakePort {
  readonly sent: unknown[] = [];
  private readonly messageListeners: Array<Listener<[unknown]>> = [];
  private readonly disconnectListeners: Array<Listener<[]>> = [];
  failNextPost = false;

  readonly onMessage = { addListener: (fn: Listener<[unknown]>) => this.messageListeners.push(fn) };
  readonly onDisconnect = { addListener: (fn: Listener<[]>) => this.disconnectListeners.push(fn) };

  postMessage(message: unknown): void {
    if (this.failNextPost) {
      this.failNextPost = false;
      throw new Error('Attempting to use a disconnected port object');
    }
    this.sent.push(message);
  }

  deliver(message: unknown): void {
    this.messageListeners.forEach((fn) => fn(message));
  }

  disconnect(): void {
    this.disconnectListeners.forEach((fn) => fn());
  }
}

const runtime = vi.hoisted(() => ({
  connectNative: vi.fn(),
  lastError: undefined as { message: string } | undefined,
}));

vi.mock('wxt/browser', () => ({ browser: { runtime } }));
vi.mock('@/lib/log', () => ({ log: { warn: vi.fn(), error: vi.fn() } }));

const { BridgeClient } = await import('./bridge');
const { log } = await import('@/lib/log');

const DEFAULT_MAC_PAYLOADS: { [K in BridgeMessageType]: BridgePayloadByType[K] } = {
  hello: { client: 'macos-host' },
  hello_ack: { enabled: true, learningEnabled: false, consentGeneration: 0 },
  context_event: { rootKey: 'chrome', contextKey: 'tab', domVersion: 1, isFocused: true },
  candidate_offer: {
    candidateId: 'cand_1',
    targetSummary: 'Open in Workflow Mirror',
    targetKind: 'workflow',
    targetRef: 'https://linear.app/team/issue',
    reason: 'Supported connector page detected',
    expiresAtMs: 1_764_633_720_000,
    allowedAction: 'open-workflow-console',
  },
  candidate_clear: { reason: 'no_matching_candidate' },
  preview_decision: { choice: 'dismiss' },
  execute_action: { candidateId: 'cand_1' },
  action_result: { candidateId: 'cand_1', status: 'opened', butlerInitiated: true },
  consent_update: { enabled: true },
  host_status: { status: 'mac_not_running' },
  workflow_draft: {
    draftId: 'draft_1',
    name: 'Triage issue',
    createdAtMs: 1_764_633_600_000,
    steps: [{ stepId: 'step_1', at: 1_764_633_600_000, kind: 'visit', site: 'Linear', path: '/team/issue' }],
  },
  workflow_draft_ack: { draftId: 'draft_1', status: 'accepted' },
  activity_sync: { revision: 1, enabled: true, mode: 'listening', recordingSteps: 0, runs: [] },
  active_reflection_open: { draftId: 'draft_1' },
  active_reflection_ack: { draftId: 'draft_1', status: 'opened' },
  workflow_saved: { workflowId: 'workflow_1', name: 'Triage issue', version: 1 },
};

const VALID_CONTEXT_EVENT = {
  rootKey: 'chrome',
  contextKey: 'tab',
  origin: 'https://linear.app',
  normalizedPath: '/team/issue',
  domVersion: 1,
  isFocused: true,
} as const;

function macEnvelope<T extends BridgeMessageType>(
  type: T,
  payload?: Partial<BridgePayloadByType[T]> | Record<string, unknown>,
  generation = 7,
): BridgeEnvelope {
  const merged = payload && Object.keys(payload).length > 0 ? payload : DEFAULT_MAC_PAYLOADS[type];
  return {
    protocolVersion: 1,
    msgId: `mac_${type}`,
    sourceClient: 'macos',
    generation,
    sentAtMs: 1,
    type,
    payload: merged as BridgePayloadByType[T],
  } as BridgeEnvelope;
}

function setup() {
  const ports: FakePort[] = [];
  runtime.connectNative.mockImplementation(() => {
    const port = new FakePort();
    ports.push(port);
    return port;
  });
  const envelopes: BridgeEnvelope[] = [];
  const statuses: BridgeStatus[] = [];
  const reasons: Array<BridgeOfflineReason | null> = [];
  const client = new BridgeClient({
    onEnvelope: (e) => envelopes.push(e),
    onStatus: (s, reason) => {
      statuses.push(s);
      reasons.push(reason);
    },
  });
  return { client, ports, envelopes, statuses, reasons, latest: () => ports.at(-1)! };
}

beforeEach(() => {
  vi.useFakeTimers();
  runtime.connectNative.mockReset();
  runtime.lastError = undefined;
  vi.mocked(log.warn).mockClear();
});

afterEach(() => {
  vi.useRealTimers();
});

describe('BridgeClient: connect and handshake', () => {
  it('connects to the Butler host and sends hello first', () => {
    const { client, latest, statuses } = setup();
    client.connect();

    expect(runtime.connectNative).toHaveBeenCalledWith('com.metacogna.butler.bridge');
    expect(statuses).toEqual(['connecting']);
    expect(latest().sent).toHaveLength(1);
    expect(latest().sent[0]).toMatchObject({
      protocolVersion: 1,
      sourceClient: 'chrome',
      type: 'hello',
      generation: 0,
      payload: { client: 'chrome-extension' },
    });
  });

  it('becomes connected on hello_ack and adopts the Mac generation', () => {
    const { client, latest, statuses, envelopes } = setup();
    client.connect();
    latest().deliver(macEnvelope('hello_ack', { enabled: true, learningEnabled: false, consentGeneration: 2 }, 9));

    expect(client.status).toBe('connected');
    expect(statuses).toEqual(['connecting', 'connected']);
    expect(envelopes.map((e) => e.type)).toEqual(['hello_ack']);

    client.send('context_event', VALID_CONTEXT_EVENT);
    expect(latest().sent[1]).toMatchObject({ type: 'context_event', generation: 9 });
  });

  it('ignores a second connect while a port is open', () => {
    const { client } = setup();
    client.connect();
    client.connect();
    expect(runtime.connectNative).toHaveBeenCalledTimes(1);
  });

  it('forwards other Mac envelopes without changing status', () => {
    const { client, latest, envelopes } = setup();
    client.connect();
    latest().deliver(macEnvelope('candidate_offer'));
    expect(envelopes.map((e) => e.type)).toEqual(['candidate_offer']);
    expect(client.status).toBe('connecting');
  });
});

describe('BridgeClient: inbound validation', () => {
  it.each([
    ['a legacy non-envelope status frame', { protocolVersion: 1, status: 'mac_host_unavailable' }],
    ['an envelope from a non-Mac source', { ...macEnvelope('hello_ack'), sourceClient: 'chrome' }],
    ['an unknown message type', { ...macEnvelope('hello_ack'), type: 'post_comment' }],
    ['an extra top-level field', { ...macEnvelope('hello_ack'), unexpectedField: 'x' }],
    ['an invalid payload missing required fields', { ...macEnvelope('candidate_offer'), payload: { candidateId: 'c1' } }],
    ['a non-object', 'hello'],
  ])('drops %s and logs only a generic warning', (_label, raw) => {
    const { client, latest, envelopes } = setup();
    client.connect();
    latest().deliver(raw);

    expect(envelopes).toEqual([]);
    expect(client.status).toBe('connecting');
    expect(log.warn).toHaveBeenCalledWith('bridge dropped malformed envelope');
  });
});

describe('BridgeClient: send', () => {
  it('returns false and sends nothing before connect', () => {
    const { client } = setup();
    expect(client.send('consent_update', { enabled: false })).toBe(false);
  });

  it('stamps butlerInitiated only when given', () => {
    const { client, latest } = setup();
    client.connect();
    client.send('context_event', VALID_CONTEXT_EVENT);
    client.send('context_event', VALID_CONTEXT_EVENT, true);
    expect(latest().sent[1]).not.toHaveProperty('butlerInitiated');
    expect(latest().sent[2]).toMatchObject({ butlerInitiated: true });
  });

  it('returns false when the port throws on post', () => {
    const { client, latest } = setup();
    client.connect();
    latest().failNextPost = true;
    expect(client.send('consent_update', { enabled: false })).toBe(false);
    expect(log.warn).toHaveBeenCalledWith('bridge send consent_update failed', expect.any(Error));
  });
});

describe('BridgeClient: disconnect and backoff', () => {
  it('goes offline quietly when the host is missing and retries 1s, 5s, 15s, 60s, then every 5 min', () => {
    const { client, latest, statuses } = setup();
    runtime.lastError = { message: 'Specified native messaging host not found.' };
    client.connect();
    latest().disconnect();
    expect(client.status).toBe('offline');
    expect(statuses).toEqual(['connecting', 'offline']);
    expect(log.warn).toHaveBeenCalledWith('bridge disconnected', 'Specified native messaging host not found.');

    const delays = [1_000, 5_000, 15_000, 60_000, 300_000, 300_000];
    delays.forEach((delay, i) => {
      vi.advanceTimersByTime(delay - 1);
      expect(runtime.connectNative).toHaveBeenCalledTimes(i + 1);
      vi.advanceTimersByTime(1);
      expect(runtime.connectNative).toHaveBeenCalledTimes(i + 2);
      latest().disconnect();
    });
  });

  it('resets backoff after a successful hello_ack', () => {
    const { client, latest } = setup();
    client.connect();
    latest().disconnect();
    vi.advanceTimersByTime(1_000);
    latest().disconnect();
    vi.advanceTimersByTime(5_000);
    latest().deliver(macEnvelope('hello_ack'));
    latest().disconnect();

    vi.advanceTimersByTime(999);
    expect(runtime.connectNative).toHaveBeenCalledTimes(3);
    vi.advanceTimersByTime(1);
    expect(runtime.connectNative).toHaveBeenCalledTimes(4);
  });

  it('treats a throwing connectNative like a disconnect', () => {
    const { client, statuses } = setup();
    runtime.connectNative.mockImplementationOnce(() => {
      throw new Error('Access to the specified native messaging host is forbidden.');
    });
    client.connect();
    expect(client.status).toBe('offline');
    expect(statuses).toEqual(['connecting', 'offline']);
    expect(log.warn).toHaveBeenCalledWith('bridge connect failed', expect.any(Error));

    vi.advanceTimersByTime(1_000);
    expect(runtime.connectNative).toHaveBeenCalledTimes(2);
  });

  it('never schedules two retries at once', () => {
    const { client, latest } = setup();
    client.connect();
    const port = latest();
    port.disconnect();
    port.disconnect();
    vi.advanceTimersByTime(1_000);
    expect(runtime.connectNative).toHaveBeenCalledTimes(2);
  });

  it('does not log when the Mac app simply is not running (no lastError)', () => {
    const { client, latest } = setup();
    client.connect();
    latest().disconnect();
    expect(log.warn).not.toHaveBeenCalled();
    expect(client.status).toBe('offline');
  });
});

describe('BridgeClient: offline reasons', () => {
  it('reports mac_not_running when the helper says so before exiting', () => {
    const { client, latest, envelopes, reasons } = setup();
    client.connect();
    latest().deliver(macEnvelope('host_status', { status: 'mac_not_running' }, 0));
    runtime.lastError = { message: 'Native host has exited.' };
    latest().disconnect();

    expect(client.status).toBe('offline');
    expect(client.offlineReason).toBe('mac_not_running');
    expect(reasons.at(-1)).toBe('mac_not_running');
    expect(envelopes).toEqual([]);
  });

  it.each([
    ['Specified native messaging host not found.', 'not_installed'],
    ['Access to the specified native messaging host is forbidden.', 'not_allowed'],
    ['Native host has exited.', 'unknown'],
    [undefined, 'unknown'],
  ] as const)('maps lastError %j to %s', (message, reason) => {
    const { client, latest } = setup();
    runtime.lastError = message ? { message } : undefined;
    client.connect();
    latest().disconnect();
    expect(client.offlineReason).toBe(reason);
  });

  it('maps a throwing connectNative the same way', () => {
    const { client } = setup();
    runtime.connectNative.mockImplementationOnce(() => {
      throw new Error('Access to the specified native messaging host is forbidden.');
    });
    client.connect();
    expect(client.offlineReason).toBe('not_allowed');
  });

  it('has no reason while connecting or connected, and a stale host_status does not leak into the next attempt', () => {
    const { client, latest, reasons } = setup();
    client.connect();
    expect(client.offlineReason).toBeNull();
    latest().deliver(macEnvelope('host_status', { status: 'mac_not_running' }, 0));
    latest().disconnect();
    expect(client.offlineReason).toBe('mac_not_running');

    vi.advanceTimersByTime(1_000);
    expect(client.offlineReason).toBeNull();
    latest().deliver(macEnvelope('hello_ack'));
    expect(client.status).toBe('connected');
    expect(reasons.at(-1)).toBeNull();

    runtime.lastError = { message: 'Native host has exited.' };
    latest().disconnect();
    expect(client.offlineReason).toBe('unknown');
  });

  it('ignores a host_status with an unknown status value', () => {
    const { client, latest } = setup();
    client.connect();
    latest().deliver(macEnvelope('host_status', { status: 'something_else' }, 0));
    latest().disconnect();
    expect(client.offlineReason).toBe('unknown');
  });

  it('reports update_required when hello_ack supportedVersions excludes protocolVersion 1', () => {
    const { client, latest, envelopes, reasons } = setup();
    client.connect();
    latest().deliver({
      ...macEnvelope('hello_ack', { supportedVersions: [2] }, 0),
      protocolVersion: 2,
    });

    expect(client.status).toBe('offline');
    expect(client.offlineReason).toBe('update_required');
    expect(reasons.at(-1)).toBe('update_required');
    expect(envelopes).toEqual([]);
  });
});

describe('BridgeClient: generation sync', () => {
  function connected(generation = 5) {
    const ctx = setup();
    ctx.client.connect();
    ctx.latest().deliver(macEnvelope('hello_ack', undefined, generation));
    ctx.envelopes.length = 0;
    return ctx;
  }

  it('adopts a higher generation pushed by the Mac', () => {
    const { client, latest } = connected(5);
    latest().deliver(macEnvelope('candidate_clear', { reason: 'expired' }, 8));
    client.send('context_event', VALID_CONTEXT_EVENT);
    expect(latest().sent.at(-1)).toMatchObject({ generation: 8 });
  });

  it.each(['candidate_offer', 'candidate_clear', 'action_result'] as const)(
    'drops a %s older than the current generation',
    (type) => {
      const { latest, envelopes } = connected(5);
      latest().deliver(macEnvelope(type, undefined, 4));
      expect(envelopes).toEqual([]);
    },
  );

  it('still applies consent pushes regardless of generation (consentGeneration guards those)', () => {
    const { latest, envelopes } = connected(5);
    latest().deliver(macEnvelope('consent_update', { enabled: false }, 1));
    expect(envelopes.map((e) => e.type)).toEqual(['consent_update']);
  });

  it('accepts a lower generation in hello_ack, since the Mac app may have restarted', () => {
    const { client, latest } = connected(9);
    latest().disconnect();
    vi.advanceTimersByTime(1_000);
    latest().deliver(macEnvelope('hello_ack', undefined, 0));
    client.send('context_event', VALID_CONTEXT_EVENT);
    expect(latest().sent.at(-1)).toMatchObject({ generation: 0 });
  });
});
