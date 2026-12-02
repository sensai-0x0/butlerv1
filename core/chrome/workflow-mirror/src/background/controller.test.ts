import { beforeEach, describe, expect, it, vi } from 'vitest';
import type {
  ActiveReflectionAckPayload,
  BridgeEnvelope,
  BridgeMessageType,
  BridgePayloadByType,
  WorkflowSavedPayload,
} from '@/contracts/bridge';
import type { BridgeOfflineReason, BridgeStatus, PresenceView } from '@/contracts/messages';

const bridge = vi.hoisted(() => ({
  connect: vi.fn(),
  send: vi.fn(),
  status: 'offline' as BridgeStatus,
  offlineReason: 'unknown' as BridgeOfflineReason | null,
  handlers: null as null | {
    onEnvelope: (envelope: BridgeEnvelope) => void;
    onStatus: (status: BridgeStatus, offlineReason: BridgeOfflineReason | null) => void;
  },
}));

vi.mock('./bridge', () => ({
  BridgeClient: class {
    constructor(handlers: NonNullable<typeof bridge.handlers>) {
      bridge.handlers = handlers;
    }

    get status(): BridgeStatus {
      return bridge.status;
    }

    get offlineReason(): BridgeOfflineReason | null {
      return bridge.offlineReason;
    }

    connect(): void {
      bridge.connect();
    }

    send(type: BridgeMessageType, payload: unknown): boolean {
      return bridge.send(type, payload) as boolean;
    }
  },
}));

vi.mock('./windows', () => ({
  EMPTY_CONTEXT: { windows: 0, tabs: 0, watchedTabs: 0, activeSite: null, activeWatched: false },
  WindowTracker: class {
    start(): void {}
    refreshContext(): void {}
  },
}));

const { Controller } = await import('./controller');

function setup() {
  const controller = new Controller();
  let current: PresenceView | null = null;
  controller.attachView((view) => {
    current = view;
  });
  return {
    controller,
    view: (): PresenceView => {
      if (!current) throw new Error('Controller did not publish a view');
      return current;
    },
  };
}

function macEnvelope<T extends BridgeMessageType>(type: T, payload: BridgePayloadByType[T]): BridgeEnvelope {
  return {
    protocolVersion: 1,
    msgId: `mac_${type}`,
    sourceClient: 'macos',
    generation: 1,
    sentAtMs: 1,
    type,
    payload,
  } as BridgeEnvelope;
}

function deliver(type: 'active_reflection_ack', payload: ActiveReflectionAckPayload): void;
function deliver(type: 'workflow_saved', payload: WorkflowSavedPayload): void;
function deliver(type: 'active_reflection_ack' | 'workflow_saved', payload: ActiveReflectionAckPayload | WorkflowSavedPayload): void {
  if (!bridge.handlers) throw new Error('Bridge handlers were not registered');
  bridge.handlers.onEnvelope(macEnvelope(type, payload));
}

beforeEach(() => {
  bridge.connect.mockReset();
  bridge.send.mockReset().mockReturnValue(true);
  bridge.status = 'offline';
  bridge.offlineReason = 'unknown';
  bridge.handlers = null;
});

describe('Controller Active Reflection', () => {
  it('sends an explicit request through BridgeClient and publishes the acknowledgement', () => {
    const { controller, view } = setup();
    expect(view().activeReflection).toEqual({ status: 'idle' });

    controller.handlePopupRequest({ type: 'open-active-reflection' });
    expect(bridge.send).toHaveBeenCalledWith('active_reflection_open', {});
    expect(view().activeReflection).toEqual({ status: 'opening' });

    deliver('active_reflection_ack', { status: 'opened', draftId: 'draft_1' });
    expect(view().activeReflection).toEqual({ status: 'opened', draftId: 'draft_1' });
  });

  it('passes an optional draft ID without adding other payload fields', () => {
    const { controller } = setup();
    controller.handlePopupRequest({ type: 'open-active-reflection', draftId: 'draft_1' });
    expect(bridge.send).toHaveBeenCalledWith('active_reflection_open', { draftId: 'draft_1' });
  });

  it('publishes unavailable acknowledgements', () => {
    const { controller, view } = setup();
    controller.handlePopupRequest({ type: 'open-active-reflection' });
    deliver('active_reflection_ack', { status: 'unavailable' });
    expect(view().activeReflection).toEqual({ status: 'unavailable' });
  });

  it('publishes typed workflow save confirmations', () => {
    const { view } = setup();
    const saved = { workflowId: 'workflow_1', name: 'Weekly review', version: 2 };
    deliver('workflow_saved', saved);
    expect(view().workflowSaved).toEqual(saved);
  });

  it('does not report success when the bridge cannot send', () => {
    bridge.send.mockReturnValue(false);
    const { controller, view } = setup();
    controller.handlePopupRequest({ type: 'open-active-reflection' });
    expect(view().activeReflection).toEqual({ status: 'idle' });
    expect(view().bridge).toBe('offline');
  });

  it('clears a pending request if the bridge goes offline', () => {
    const { controller, view } = setup();
    controller.handlePopupRequest({ type: 'open-active-reflection' });
    expect(view().activeReflection).toEqual({ status: 'opening' });

    bridge.status = 'offline';
    bridge.offlineReason = 'mac_not_running';
    bridge.handlers?.onStatus('offline', 'mac_not_running');
    expect(view().activeReflection).toEqual({ status: 'idle' });
    expect(view().bridgeOffline).toBe('mac_not_running');
  });
});
