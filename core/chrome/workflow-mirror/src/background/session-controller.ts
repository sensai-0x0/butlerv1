import {
  CandidateOfferPayloadSchema,
  normalizeCandidateOffer,
  type BridgeEnvelope,
  type NormalizedCandidateOffer,
} from '@/contracts/bridge';
import { OpenResultSchema } from '@/contracts/candidate';
import {
  PopupStateResponseSchema,
  type PopupDecisionResponse,
  type PopupStateResponse,
  type PopupStatus,
  type StartWorkflowResponse,
} from '@/contracts/runtime-messages';
import type { BrowserSnapshot } from '@/contracts/snapshots';
import type { ExplicitTabContext, TabCaptureRequest, TabCaptureResult, TabCaptureSource } from './tab-context-adapter';

export const EVAL_CAP_MS = 750;
export const CANDIDATE_EXPIRY_MS = 120_000;
export const BADGE_SUGGESTION_TITLE = 'Butler: 1 suggestion for this page';
const NO_SUGGESTION_MESSAGE = 'No suggestion for this page';
const CLIENT_CALL_DEC1_PATTERN = /client call\s*[—-]\s*december 1/i;

export type SessionStatus = PopupStatus | 'validating';

export type CandidateEvaluator = (
  context: ExplicitTabContext,
  nowMs: number,
) => Promise<NormalizedCandidateOffer | null> | NormalizedCandidateOffer | null;

export type OpenExecutor = (
  candidate: NormalizedCandidateOffer,
  snapshot: BrowserSnapshot | null,
) => Promise<void> | void;

export type TabContextReader = Readonly<{
  captureExplicitContext: (request: TabCaptureRequest) => Promise<TabCaptureResult>;
  resolveActiveWebTabId?: () => Promise<number | undefined>;
  getLastActiveWebTabId?: () => number | undefined;
}>;

export type SessionControllerDeps = Readonly<{
  tabAdapter: TabContextReader;
  evaluateCandidate?: CandidateEvaluator;
  executeOpen?: OpenExecutor;
  onStateChange?: () => void;
  onNegativeSignal?: (candidateId: string) => void;
  now?: () => number;
}>;

type TabSessionState = {
  status: SessionStatus;
  generation: number;
  candidate: NormalizedCandidateOffer | null;
  snapshot: BrowserSnapshot | null;
  message: string | null;
  evalTimer: ReturnType<typeof setTimeout> | null;
  expiryTimer: ReturnType<typeof setTimeout> | null;
};

export function dismissalKey(
  tabId: number,
  origin: string,
  normalizedPath: string,
  domVersion: number,
): string {
  return `${tabId}\u0000${origin}${normalizedPath}\u0000${domVersion}`;
}

export function defaultEvaluateCandidate(
  context: ExplicitTabContext,
  nowMs: number,
): NormalizedCandidateOffer | null {
  const haystack = `${context.title}\n${context.selectionText}\n${context.visibleText}`;
  if (!CLIENT_CALL_DEC1_PATTERN.test(haystack)) {
    return null;
  }
  return {
    candidateId: `cand-q3-onboarding-${context.snapshot.generation}`,
    targetSummary: 'Open Q3 customer onboarding update',
    targetKind: 'workflow',
    targetRef: 'Q3 customer onboarding',
    reason: 'Meeting note "Client call — December 1" detected',
    expiresAtMs: nowMs + CANDIDATE_EXPIRY_MS,
    allowedAction: 'open-workflow-console',
    evidence: {
      kind: 'meeting_note_match',
      reason: 'Meeting note "Client call — December 1" detected',
    },
  };
}

export class SessionController {
  private readonly tabAdapter: TabContextReader;
  private readonly evaluateCandidate: CandidateEvaluator;
  private readonly executeOpen: OpenExecutor;
  private readonly onStateChange: (() => void) | undefined;
  private readonly onNegativeSignal: ((candidateId: string) => void) | undefined;
  private readonly now: () => number;
  private readonly sessions = new Map<number, TabSessionState>();
  private readonly dismissedKeys = new Set<string>();
  private activeTabId: number | undefined;

  constructor(deps: SessionControllerDeps) {
    this.tabAdapter = deps.tabAdapter;
    this.evaluateCandidate = deps.evaluateCandidate ?? defaultEvaluateCandidate;
    this.executeOpen = deps.executeOpen ?? (() => undefined);
    this.onStateChange = deps.onStateChange;
    this.onNegativeSignal = deps.onNegativeSignal;
    this.now = deps.now ?? (() => Date.now());
  }

  setActiveTab(tabId: number): void {
    this.activeTabId = tabId;
    this.onStateChange?.();
  }

  getActiveTabId(): number | undefined {
    return this.activeTabId ?? this.tabAdapter.getLastActiveWebTabId?.();
  }

  getSessionStatus(tabId?: number): SessionStatus {
    const resolvedTabId = tabId ?? this.getActiveTabId();
    if (resolvedTabId === undefined) return 'idle';
    return this.sessions.get(resolvedTabId)?.status ?? 'idle';
  }

  hasActiveCandidate(tabId?: number): boolean {
    const resolved = tabId ?? this.getActiveTabId();
    if (resolved === undefined) return false;
    const state = this.getPopupState(resolved);
    return state.status === 'available' && state.candidate !== null;
  }

  async startWorkflow(input: {
    tabId?: number;
    source: TabCaptureSource;
    selectionText?: string;
  }): Promise<StartWorkflowResponse> {
    const tabId =
      input.tabId ??
      this.activeTabId ??
      (await this.tabAdapter.resolveActiveWebTabId?.()) ??
      this.tabAdapter.getLastActiveWebTabId?.();
    if (tabId === undefined) {
      return { ok: false, error: 'No active web tab available' };
    }

    this.activeTabId = tabId;
    const session = this.ensureSession(tabId);
    this.clearTimers(session);
    session.generation += 1;
    const evalGeneration = session.generation;
    session.status = 'evaluating';
    session.candidate = null;
    session.snapshot = null;
    session.message = null;
    this.onStateChange?.();

    const capture = await this.tabAdapter.captureExplicitContext({
      tabId,
      source: input.source,
      generation: evalGeneration,
      selectionText: input.selectionText,
    });

    if (session.generation !== evalGeneration) {
      return { ok: false, error: 'Context changed during capture' };
    }

    if (!capture.ok) {
      session.status = 'idle';
      session.message = NO_SUGGESTION_MESSAGE;
      this.onStateChange?.();
      return { ok: false, error: capture.reason };
    }

    const { snapshot } = capture.context;
    const suppressedKey = dismissalKey(
      snapshot.tabId,
      snapshot.origin,
      snapshot.normalizedPath,
      snapshot.domVersion,
    );
    if (this.dismissedKeys.has(suppressedKey)) {
      session.status = 'idle';
      session.candidate = null;
      session.snapshot = snapshot;
      session.message = NO_SUGGESTION_MESSAGE;
      this.onStateChange?.();
      return { ok: true };
    }

    const evalOutcome = await this.runEvaluationWithCap(session, evalGeneration, capture.context);
    if (session.generation !== evalGeneration) {
      return { ok: false, error: 'Context invalidated during evaluation' };
    }

    if (evalOutcome === 'timed_out') {
      session.status = 'idle';
      session.candidate = null;
      session.snapshot = null;
      session.message = NO_SUGGESTION_MESSAGE;
      this.onStateChange?.();
      return { ok: false, error: 'Evaluation timed out' };
    }

    if (!evalOutcome) {
      session.status = 'idle';
      session.candidate = null;
      session.snapshot = snapshot;
      session.message = NO_SUGGESTION_MESSAGE;
      this.onStateChange?.();
      return { ok: true };
    }

    const ttlMs = Math.max(0, evalOutcome.expiresAtMs - this.now());
    if (ttlMs === 0) {
      session.status = 'idle';
      session.candidate = null;
      session.snapshot = null;
      session.message = NO_SUGGESTION_MESSAGE;
      this.onStateChange?.();
      return { ok: true };
    }

    session.status = 'available';
    session.candidate = evalOutcome;
    session.snapshot = snapshot;
    session.message = null;
    session.expiryTimer = setTimeout(() => {
      if (session.generation !== evalGeneration) return;
      session.expiryTimer = null;
      session.status = 'idle';
      session.candidate = null;
      session.snapshot = null;
      session.message = NO_SUGGESTION_MESSAGE;
      this.onStateChange?.();
    }, ttlMs);
    this.onStateChange?.();
    return { ok: true, taskId: evalOutcome.candidateId };
  }

  getPopupState(tabId?: number): PopupStateResponse {
    const resolvedTabId = tabId ?? this.getActiveTabId();
    if (resolvedTabId === undefined) {
      return PopupStateResponseSchema.parse({
        status: 'idle',
        generation: 0,
        candidate: null,
        message: NO_SUGGESTION_MESSAGE,
      });
    }

    const session = this.sessions.get(resolvedTabId);
    if (!session) {
      return PopupStateResponseSchema.parse({
        status: 'idle',
        generation: 0,
        candidate: null,
        message: NO_SUGGESTION_MESSAGE,
      });
    }

    if (
      session.status === 'available' &&
      session.candidate &&
      this.now() >= session.candidate.expiresAtMs
    ) {
      this.clearTimers(session);
      session.status = 'idle';
      session.candidate = null;
      session.snapshot = null;
      session.message = NO_SUGGESTION_MESSAGE;
      this.onStateChange?.();
    }

    const popupStatus: PopupStatus = session.status === 'validating' ? 'evaluating' : session.status;
    return PopupStateResponseSchema.parse({
      status: popupStatus,
      generation: session.generation,
      candidate: session.candidate,
      message: session.candidate ? null : (session.message ?? NO_SUGGESTION_MESSAGE),
    });
  }

  async handlePopupDecision(
    input: {
      type?: 'popup_decision';
      decision: 'open' | 'dismiss' | 'cancel';
      candidateId?: string;
      generation: number;
    },
    tabId?: number,
  ): Promise<PopupDecisionResponse> {
    const resolvedTabId = tabId ?? this.getActiveTabId();
    const session = resolvedTabId !== undefined ? this.sessions.get(resolvedTabId) : undefined;

    if (!session || !session.candidate) {
      if (input.decision === 'cancel') {
        return { ok: true };
      }
      if (input.decision === 'open') {
        return {
          ok: false,
          result: OpenResultSchema.parse({
            candidateId: input.candidateId ?? 'none',
            generation: session?.generation ?? 0,
            status: 'stale-context',
            butlerInitiated: true,
            reason: 'No active candidate',
          }),
          error: 'No active candidate',
        };
      }
      return { ok: false, error: 'No active candidate' };
    }

    const activeCandidate = session.candidate;

    if (input.decision === 'cancel') {
      return { ok: true };
    }

    if (input.decision === 'dismiss') {
      if (session.snapshot) {
        this.dismissedKeys.add(
          dismissalKey(
            session.snapshot.tabId,
            session.snapshot.origin,
            session.snapshot.normalizedPath,
            session.snapshot.domVersion,
          ),
        );
      }
      this.clearTimers(session);
      session.generation += 1;
      session.status = 'idle';
      session.candidate = null;
      session.snapshot = null;
      session.message = NO_SUGGESTION_MESSAGE;
      this.onStateChange?.();
      return { ok: true };
    }

    // decision === 'open'
    const isFresh =
      session.status === 'available' &&
      session.generation === input.generation &&
      (!input.candidateId || input.candidateId === activeCandidate.candidateId) &&
      this.now() < activeCandidate.expiresAtMs;

    if (!isFresh) {
      return {
        ok: false,
        result: OpenResultSchema.parse({
          candidateId: input.candidateId ?? activeCandidate.candidateId,
          generation: session.generation,
          status: 'stale-context',
          butlerInitiated: true,
          reason: 'Candidate generation or context is stale',
        }),
        error: 'stale-context',
      };
    }

    const openGeneration = session.generation;
    const openSnapshot = session.snapshot;
    session.status = 'validating';
    this.onStateChange?.();
    await this.executeOpen(activeCandidate, openSnapshot);

    if (
      session.status !== 'validating' ||
      session.generation !== openGeneration ||
      this.now() >= activeCandidate.expiresAtMs
    ) {
      return {
        ok: false,
        result: OpenResultSchema.parse({
          candidateId: activeCandidate.candidateId,
          generation: session.generation,
          status: 'stale-context',
          butlerInitiated: true,
          reason: 'Context invalidated during open',
        }),
        error: 'stale-context',
      };
    }

    this.clearTimers(session);
    session.generation += 1;
    session.status = 'idle';
    session.candidate = null;
    session.snapshot = null;
    session.message = NO_SUGGESTION_MESSAGE;
    this.onStateChange?.();

    return {
      ok: true,
      result: OpenResultSchema.parse({
        candidateId: activeCandidate.candidateId,
        generation: openGeneration,
        status: 'opened',
        butlerInitiated: true,
      }),
    };
  }

  invalidateTab(tabId: number, reason?: string): void {
    void reason;
    const session = this.sessions.get(tabId);
    if (!session) return;
    this.clearTimers(session);
    session.generation += 1;
    session.status = 'idle';
    session.candidate = null;
    session.snapshot = null;
    session.message = NO_SUGGESTION_MESSAGE;
    this.onStateChange?.();
  }

  removeTab(tabId: number): void {
    const session = this.sessions.get(tabId);
    if (session) {
      this.clearTimers(session);
      this.sessions.delete(tabId);
    }
    const prefix = `${tabId}\u0000`;
    for (const key of this.dismissedKeys) {
      if (key.startsWith(prefix)) this.dismissedKeys.delete(key);
    }
    if (this.activeTabId === tabId) {
      this.activeTabId = undefined;
    }
    this.onStateChange?.();
  }

  handleBridgeEnvelope(envelope: BridgeEnvelope): void {
    const targetTabId = this.getActiveTabId();
    if (targetTabId === undefined) return;
    if (envelope.type === 'candidate_clear') {
      this.invalidateTab(targetTabId, 'bridge_clear');
      return;
    }
    if (envelope.type !== 'candidate_offer') return;

    const parsed = CandidateOfferPayloadSchema.safeParse(envelope.payload);
    if (!parsed.success) return;
    const normalized = normalizeCandidateOffer(parsed.data);
    if (this.now() >= normalized.expiresAtMs) return;

    const session = this.ensureSession(targetTabId);
    this.clearTimers(session);
    session.generation = Math.max(session.generation + 1, envelope.generation);
    const offerGeneration = session.generation;
    session.status = 'available';
    session.candidate = normalized;
    session.message = null;
    const ttlMs = Math.max(0, normalized.expiresAtMs - this.now());
    session.expiryTimer = setTimeout(() => {
      if (session.generation !== offerGeneration) return;
      session.expiryTimer = null;
      session.status = 'idle';
      session.candidate = null;
      session.snapshot = null;
      session.message = NO_SUGGESTION_MESSAGE;
      this.onStateChange?.();
    }, ttlMs);
    this.onStateChange?.();
  }

  /** Helper method only invoked if explicit negative learning is wired in later phases. */
  protected recordNegativeSignal(candidateId: string): void {
    this.onNegativeSignal?.(candidateId);
  }

  private ensureSession(tabId: number): TabSessionState {
    let session = this.sessions.get(tabId);
    if (!session) {
      session = {
        status: 'idle',
        generation: 0,
        candidate: null,
        snapshot: null,
        message: NO_SUGGESTION_MESSAGE,
        evalTimer: null,
        expiryTimer: null,
      };
      this.sessions.set(tabId, session);
    }
    return session;
  }

  private clearTimers(session: TabSessionState): void {
    if (session.evalTimer !== null) {
      clearTimeout(session.evalTimer);
      session.evalTimer = null;
    }
    if (session.expiryTimer !== null) {
      clearTimeout(session.expiryTimer);
      session.expiryTimer = null;
    }
  }

  private runEvaluationWithCap(
    session: TabSessionState,
    evalGeneration: number,
    context: ExplicitTabContext,
  ): Promise<NormalizedCandidateOffer | null | 'timed_out'> {
    return new Promise((resolve) => {
      let settled = false;
      const finish = (value: NormalizedCandidateOffer | null | 'timed_out') => {
        if (settled) return;
        settled = true;
        if (session.evalTimer !== null) {
          clearTimeout(session.evalTimer);
          session.evalTimer = null;
        }
        resolve(value);
      };

      session.evalTimer = setTimeout(() => {
        if (session.generation === evalGeneration) {
          session.generation += 1;
          session.status = 'idle';
          session.candidate = null;
          session.snapshot = null;
          session.message = NO_SUGGESTION_MESSAGE;
          this.onStateChange?.();
        }
        finish('timed_out');
      }, EVAL_CAP_MS);

      Promise.resolve(this.evaluateCandidate(context, this.now()))
        .then((offer) => finish(offer))
        .catch(() => finish(null));
    });
  }
}
