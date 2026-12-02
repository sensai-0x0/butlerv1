import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { ExplicitTabContext, TabCaptureRequest, TabCaptureResult } from '@/background/tab-context-adapter';
import {
  CANDIDATE_EXPIRY_MS,
  EVAL_CAP_MS,
  SessionController,
  dismissalKey,
} from '@/background/session-controller';

function makeContext(overrides: Partial<ExplicitTabContext> = {}): ExplicitTabContext {
  return {
    snapshot: {
      tabId: 10,
      windowId: 1,
      origin: 'https://notes.example',
      normalizedPath: '/notes/client-call-dec-1',
      domVersion: 1,
      generation: 1,
      capturedAtMs: Date.now(),
      ...overrides.snapshot,
    },
    url: 'https://notes.example/notes/client-call-dec-1',
    title: 'Client call — December 1',
    selectionText: '',
    visibleText:
      'Client call — December 1\nWe agreed to use a phased rollout for onboarding.\nAna owns the rollout plan.',
    excludedPasswordCount: 0,
    ...overrides,
  };
}

describe('SessionController (Phase 1.3)', () => {
  beforeEach(() => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date('2026-12-01T10:00:00Z'));
  });

  afterEach(() => {
    vi.useRealTimers();
  });

  it('transitions idle -> evaluating -> available for Client call — December 1 capture', async () => {
    const adapter = {
      captureExplicitContext: vi.fn(async (req: TabCaptureRequest): Promise<TabCaptureResult> => ({
        ok: true,
        context: makeContext({
          snapshot: {
            tabId: req.tabId ?? 10,
            windowId: 1,
            origin: 'https://notes.example',
            normalizedPath: '/notes/client-call-dec-1',
            domVersion: 1,
            generation: req.generation,
            capturedAtMs: Date.now(),
          },
        }),
      })),
    };

    const controller = new SessionController({ tabAdapter: adapter });
    expect(controller.getPopupState(10).status).toBe('idle');

    const startPromise = controller.startWorkflow({ tabId: 10, source: 'toolbar_action' });
    const result = await startPromise;

    expect(result.ok).toBe(true);
    const popupState = controller.getPopupState(10);
    expect(popupState.status).toBe('available');
    expect(popupState.candidate?.targetRef).toBe('Q3 customer onboarding');
    expect(popupState.candidate?.expiresAtMs).toBe(Date.now() + CANDIDATE_EXPIRY_MS);
  });

  it('enforces the 750 ms evaluation cap and drops late evaluations', async () => {
    const adapter = {
      captureExplicitContext: vi.fn(async (req: TabCaptureRequest): Promise<TabCaptureResult> => ({
        ok: true,
        context: makeContext({
          snapshot: {
            tabId: req.tabId ?? 10,
            windowId: 1,
            origin: 'https://notes.example',
            normalizedPath: '/notes/client-call-dec-1',
            domVersion: 1,
            generation: req.generation,
            capturedAtMs: Date.now(),
          },
        }),
      })),
    };

    const slowEvaluator = vi.fn(
      () =>
        new Promise<null>((resolve) => {
          setTimeout(() => resolve(null), 800);
        }),
    );

    const controller = new SessionController({
      tabAdapter: adapter,
      evaluateCandidate: slowEvaluator,
    });

    const startPromise = controller.startWorkflow({ tabId: 10, source: 'toolbar_action' });
    expect(controller.getPopupState(10).status).toBe('evaluating');

    await vi.advanceTimersByTimeAsync(EVAL_CAP_MS);
    const res = await startPromise;

    expect(res.ok).toBe(false);
    expect(controller.getPopupState(10).status).toBe('idle');
    expect(controller.getPopupState(10).candidate).toBeNull();

    await vi.advanceTimersByTimeAsync(100);
    expect(controller.getPopupState(10).status).toBe('idle');
  });

  it('invalidates in-flight evaluation when monotonic generation increments', async () => {
    const adapter = {
      captureExplicitContext: vi.fn(async (req: TabCaptureRequest): Promise<TabCaptureResult> => ({
        ok: true,
        context: makeContext({
          snapshot: {
            tabId: req.tabId ?? 10,
            windowId: 1,
            origin: 'https://notes.example',
            normalizedPath: '/notes/client-call-dec-1',
            domVersion: 1,
            generation: req.generation,
            capturedAtMs: Date.now(),
          },
        }),
      })),
    };

    let resolveEval: ((value: null) => void) | undefined;
    const controller = new SessionController({
      tabAdapter: adapter,
      evaluateCandidate: () =>
        new Promise((resolve) => {
          resolveEval = resolve;
        }),
    });

    const promise = controller.startWorkflow({ tabId: 10, source: 'toolbar_action' });
    await vi.advanceTimersByTimeAsync(10);
    const genBefore = controller.getPopupState(10).generation;
    controller.invalidateTab(10, 'navigation');
    const genAfter = controller.getPopupState(10).generation;

    expect(genAfter).toBeGreaterThan(genBefore);
    resolveEval?.(null);
    await promise;
    expect(controller.getPopupState(10).status).toBe('idle');
    expect(controller.getPopupState(10).candidate).toBeNull();
  });

  it('expires candidates after 120,000 ms', async () => {
    const adapter = {
      captureExplicitContext: vi.fn(async (req: TabCaptureRequest): Promise<TabCaptureResult> => ({
        ok: true,
        context: makeContext({
          snapshot: {
            tabId: req.tabId ?? 10,
            windowId: 1,
            origin: 'https://notes.example',
            normalizedPath: '/notes/client-call-dec-1',
            domVersion: 1,
            generation: req.generation,
            capturedAtMs: Date.now(),
          },
        }),
      })),
    };

    const controller = new SessionController({ tabAdapter: adapter });
    await controller.startWorkflow({ tabId: 10, source: 'toolbar_action' });
    expect(controller.getPopupState(10).status).toBe('available');

    await vi.advanceTimersByTimeAsync(CANDIDATE_EXPIRY_MS + 1);
    expect(controller.getPopupState(10).status).toBe('idle');
    expect(controller.getPopupState(10).candidate).toBeNull();
  });

  it('suppresses dismissed candidate for (tabId, origin+normalizedPath, domVersion) until domVersion, path, or tab changes', async () => {
    let domVersion = 1;
    let normalizedPath = '/notes/client-call-dec-1';
    let currentTabId = 10;

    const adapter = {
      captureExplicitContext: vi.fn(async (req: TabCaptureRequest): Promise<TabCaptureResult> => ({
        ok: true,
        context: makeContext({
          snapshot: {
            tabId: req.tabId ?? currentTabId,
            windowId: 1,
            origin: 'https://notes.example',
            normalizedPath,
            domVersion,
            generation: req.generation,
            capturedAtMs: Date.now(),
          },
        }),
      })),
    };

    const controller = new SessionController({ tabAdapter: adapter });
    await controller.startWorkflow({ tabId: 10, source: 'toolbar_action' });
    const first = controller.getPopupState(10);
    expect(first.status).toBe('available');
    expect(dismissalKey(10, 'https://notes.example', '/notes/client-call-dec-1', 1)).toBeTruthy();

    const dismissRes = await controller.handlePopupDecision(
      {
        type: 'popup_decision',
        decision: 'dismiss',
        candidateId: first.candidate?.candidateId,
        generation: first.generation,
      },
      10,
    );
    expect(dismissRes.ok).toBe(true);
    expect(controller.getPopupState(10).status).toBe('idle');

    // Re-evaluating identical (tabId, origin+normalizedPath, domVersion) stays suppressed
    await controller.startWorkflow({ tabId: 10, source: 'toolbar_action' });
    expect(controller.getPopupState(10).status).toBe('idle');
    expect(controller.getPopupState(10).candidate).toBeNull();

    // Bumping domVersion re-enables candidate
    domVersion = 2;
    await controller.startWorkflow({ tabId: 10, source: 'toolbar_action' });
    expect(controller.getPopupState(10).status).toBe('available');

    // Dismiss again, then change normalizedPath -> re-enables candidate
    const second = controller.getPopupState(10);
    await controller.handlePopupDecision(
      {
        type: 'popup_decision',
        decision: 'dismiss',
        candidateId: second.candidate?.candidateId,
        generation: second.generation,
      },
      10,
    );
    normalizedPath = '/notes/client-call-dec-2';
    await controller.startWorkflow({ tabId: 10, source: 'toolbar_action' });
    expect(controller.getPopupState(10).status).toBe('available');

    // Changing tabId also evaluates independently
    currentTabId = 11;
    normalizedPath = '/notes/client-call-dec-1';
    domVersion = 1;
    await controller.startWorkflow({ tabId: 11, source: 'toolbar_action' });
    expect(controller.getPopupState(11).status).toBe('available');
  });

  it('preserves candidate on Esc (cancel) with zero negative learning signal', async () => {
    const adapter = {
      captureExplicitContext: vi.fn(async (req: TabCaptureRequest): Promise<TabCaptureResult> => ({
        ok: true,
        context: makeContext({
          snapshot: {
            tabId: req.tabId ?? 10,
            windowId: 1,
            origin: 'https://notes.example',
            normalizedPath: '/notes/client-call-dec-1',
            domVersion: 1,
            generation: req.generation,
            capturedAtMs: Date.now(),
          },
        }),
      })),
    };
    const onNegativeSignal = vi.fn();

    const controller = new SessionController({ tabAdapter: adapter, onNegativeSignal });
    await controller.startWorkflow({ tabId: 10, source: 'toolbar_action' });
    const state = controller.getPopupState(10);

    const cancelRes = await controller.handlePopupDecision(
      {
        type: 'popup_decision',
        decision: 'cancel',
        candidateId: state.candidate?.candidateId,
        generation: state.generation,
      },
      10,
    );

    expect(cancelRes.ok).toBe(true);
    expect(onNegativeSignal).not.toHaveBeenCalled();
    expect(controller.getPopupState(10).status).toBe('available');
    expect(controller.getPopupState(10).candidate?.candidateId).toBe(state.candidate?.candidateId);
  });

  it('re-validates generation and expiry on open and stamps butlerInitiated: true or returns stale-context', async () => {
    const adapter = {
      captureExplicitContext: vi.fn(async (req: TabCaptureRequest): Promise<TabCaptureResult> => ({
        ok: true,
        context: makeContext({
          snapshot: {
            tabId: req.tabId ?? 10,
            windowId: 1,
            origin: 'https://notes.example',
            normalizedPath: '/notes/client-call-dec-1',
            domVersion: 1,
            generation: req.generation,
            capturedAtMs: Date.now(),
          },
        }),
      })),
    };
    const executeOpen = vi.fn(async () => undefined);
    const controller = new SessionController({ tabAdapter: adapter, executeOpen });

    await controller.startWorkflow({ tabId: 10, source: 'toolbar_action' });
    const state = controller.getPopupState(10);

    // Stale generation rejection
    const staleRes = await controller.handlePopupDecision(
      {
        type: 'popup_decision',
        decision: 'open',
        candidateId: state.candidate?.candidateId,
        generation: state.generation + 99,
      },
      10,
    );
    expect(staleRes.ok).toBe(false);
    expect(staleRes.result?.status).toBe('stale-context');
    expect(executeOpen).not.toHaveBeenCalled();

    // Valid open succeeds with butlerInitiated: true
    const openRes = await controller.handlePopupDecision(
      {
        type: 'popup_decision',
        decision: 'open',
        candidateId: state.candidate?.candidateId,
        generation: state.generation,
      },
      10,
    );
    expect(openRes.ok).toBe(true);
    expect(openRes.result).toEqual({
      candidateId: state.candidate?.candidateId,
      generation: state.generation,
      status: 'opened',
      butlerInitiated: true,
    });
    expect(executeOpen).toHaveBeenCalledTimes(1);
    expect(controller.getPopupState(10).status).toBe('idle');
  });

  it('transitions to validating during open to prevent concurrent double execution and detects mid-flight invalidation', async () => {
    const adapter = {
      captureExplicitContext: vi.fn(async (req: TabCaptureRequest): Promise<TabCaptureResult> => ({
        ok: true,
        context: makeContext({
          snapshot: {
            tabId: req.tabId ?? 10,
            windowId: 1,
            origin: 'https://notes.example',
            normalizedPath: '/notes/client-call-dec-1',
            domVersion: 1,
            generation: req.generation,
            capturedAtMs: Date.now(),
          },
        }),
      })),
    };

    let resolveFirstOpen: (() => void) | undefined;
    const executeOpen = vi.fn(
      () =>
        new Promise<void>((resolve) => {
          resolveFirstOpen = resolve;
        }),
    );
    const controller = new SessionController({ tabAdapter: adapter, executeOpen });

    await controller.startWorkflow({ tabId: 10, source: 'toolbar_action' });
    const state = controller.getPopupState(10);

    const firstOpenPromise = controller.handlePopupDecision(
      {
        type: 'popup_decision',
        decision: 'open',
        candidateId: state.candidate?.candidateId,
        generation: state.generation,
      },
      10,
    );

    expect(controller.getSessionStatus(10)).toBe('validating');
    expect(controller.getPopupState(10).status).toBe('evaluating');

    const concurrentSecond = await controller.handlePopupDecision(
      {
        type: 'popup_decision',
        decision: 'open',
        candidateId: state.candidate?.candidateId,
        generation: state.generation,
      },
      10,
    );
    expect(concurrentSecond.ok).toBe(false);
    expect(concurrentSecond.result?.status).toBe('stale-context');
    expect(executeOpen).toHaveBeenCalledTimes(1);

    resolveFirstOpen?.();
    const firstResult = await firstOpenPromise;
    expect(firstResult.ok).toBe(true);
    expect(firstResult.result?.status).toBe('opened');
    expect(firstResult.result?.butlerInitiated).toBe(true);
    expect(controller.getPopupState(10).status).toBe('idle');
  });

  it('returns stale-context if context is invalidated while open is executing', async () => {
    const adapter = {
      captureExplicitContext: vi.fn(async (req: TabCaptureRequest): Promise<TabCaptureResult> => ({
        ok: true,
        context: makeContext({
          snapshot: {
            tabId: req.tabId ?? 10,
            windowId: 1,
            origin: 'https://notes.example',
            normalizedPath: '/notes/client-call-dec-1',
            domVersion: 1,
            generation: req.generation,
            capturedAtMs: Date.now(),
          },
        }),
      })),
    };

    let resolveOpen: (() => void) | undefined;
    const controller = new SessionController({
      tabAdapter: adapter,
      executeOpen: () =>
        new Promise<void>((resolve) => {
          resolveOpen = resolve;
        }),
    });

    await controller.startWorkflow({ tabId: 10, source: 'toolbar_action' });
    const state = controller.getPopupState(10);

    const openPromise = controller.handlePopupDecision(
      {
        type: 'popup_decision',
        decision: 'open',
        candidateId: state.candidate?.candidateId,
        generation: state.generation,
      },
      10,
    );
    controller.invalidateTab(10, 'navigation');
    resolveOpen?.();

    const result = await openPromise;
    expect(result.ok).toBe(false);
    expect(result.result?.status).toBe('stale-context');
    expect(controller.getPopupState(10).status).toBe('idle');
  });
});
