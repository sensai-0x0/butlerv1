import Foundation

/// 5-state lifecycle controller enforcing quiet reveal-then-decide invariants:
/// monotonic `generation`, 750ms evaluation cap, 2-minute candidate expiry,
/// version-scoped dismissal suppression, and `Escape` vs `Dismiss` separation.
public actor Controller {
    public enum State: String, Sendable, Equatable {
        case idle
        case evaluating
        case available
        case previewing
        case validating
    }

    public struct PolicyConfig: Sendable, Equatable {
        public var evaluationDeadlineMs: Int64
        public var candidateTTLMs: Int64

        public init(evaluationDeadlineMs: Int64 = 750, candidateTTLMs: Int64 = 120_000) {
            self.evaluationDeadlineMs = evaluationDeadlineMs
            self.candidateTTLMs = candidateTTLMs
        }
    }

    public private(set) var state: State = .idle
    public private(set) var enabled: Bool = true
    public private(set) var generation: Int = 0
    public private(set) var activeSnapshot: SourceSnapshot?
    public private(set) var activeCandidate: Candidate?
    public private(set) var suppressedVersions: Set<String> = []
    public private(set) var lastOpenResult: OpenResult?

    private let clock: ClockPort
    private let config: PolicyConfig

    public init(clock: ClockPort, config: PolicyConfig = PolicyConfig()) {
        self.clock = clock
        self.config = config
    }

    public func setEnabled(_ isEnabled: Bool) {
        self.enabled = isEnabled
        if !isEnabled {
            clearActiveState()
        }
    }

    /// Invalidates all prior async evaluations on context switch or edit, unless `butlerInitiated` is true.
    public func handleContextTransition(
        snapshot: SourceSnapshot,
        butlerInitiated: Bool = false,
        evaluator: @Sendable (SourceSnapshot, Int64) async -> Candidate?
    ) async -> Candidate? {
        if butlerInitiated {
            return activeCandidate
        }

        generation += 1
        let capturedGeneration = generation
        activeSnapshot = snapshot
        activeCandidate = nil

        guard enabled else {
            state = .idle
            return nil
        }

        let suppressionKey = Self.suppressionKey(contextKey: snapshot.contextKey, version: snapshot.version)
        if suppressedVersions.contains(suppressionKey) {
            state = .idle
            return nil
        }

        state = .evaluating
        let startMs = clock.nowMs()
        let proposed = await evaluator(snapshot, startMs + config.candidateTTLMs)
        let elapsedMs = clock.nowMs() - startMs

        // Drop stale or over-budget evaluations silently.
        guard enabled,
              generation == capturedGeneration,
              elapsedMs <= config.evaluationDeadlineMs,
              let candidate = proposed,
              candidate.expiresAtMs > clock.nowMs()
        else {
            if generation == capturedGeneration {
                state = .idle
            }
            return nil
        }

        activeCandidate = candidate
        state = .available
        return candidate
    }

    public func openPreview() -> Candidate? {
        expireIfNeeded()
        guard enabled, let candidate = activeCandidate else {
            return nil
        }
        state = .previewing
        return candidate
    }

    /// Handles user preview outcome:
    /// - `cancel` (`Esc`): restores prior state and preserves candidate (zero negative feedback).
    /// - `dismiss`: suppresses `(contextKey, version)` and returns to `idle`.
    /// - `open`: validates generation/expiry and dispatches through `ActionRunnerPort`.
    public func handlePreviewChoice(
        _ choice: PreviewChoice,
        actionRunner: ActionRunnerPort? = nil
    ) async -> OpenResult? {
        expireIfNeeded()

        switch choice {
        case .cancel:
            if activeCandidate != nil {
                state = .available
            } else {
                state = .idle
            }
            return nil

        case .dismiss:
            if let snapshot = activeSnapshot {
                suppressedVersions.insert(Self.suppressionKey(contextKey: snapshot.contextKey, version: snapshot.version))
            }
            clearActiveState()
            return nil

        case .open:
            guard enabled, let candidate = activeCandidate else {
                state = .idle
                let stale = OpenResult(candidateId: "", generation: generation, status: .staleContext, reason: "No active candidate")
                lastOpenResult = stale
                return stale
            }

            let expectedGeneration = generation
            state = .validating
            guard let runner = actionRunner else {
                let opened = OpenResult(
                    candidateId: candidate.id,
                    generation: expectedGeneration,
                    status: .opened,
                    butlerInitiated: true
                )
                lastOpenResult = opened
                clearActiveState()
                return opened
            }

            let result = await runner.execute(candidate: candidate) { [weak self] in
                await self?.generation ?? -1
            }
            lastOpenResult = result
            if result.status == .opened {
                clearActiveState()
            } else if generation == expectedGeneration {
                state = .idle
                activeCandidate = nil
            }
            return result
        }
    }

    /// Expires stale candidate silently without unsolicited warning toasts.
    @discardableResult
    public func expireIfNeeded() -> Bool {
        guard let candidate = activeCandidate else { return false }
        if clock.nowMs() >= candidate.expiresAtMs {
            activeCandidate = nil
            state = .idle
            return true
        }
        return false
    }

    public func resetSuppressionForTesting() {
        suppressedVersions.removeAll()
    }

    private func clearActiveState() {
        generation += 1
        activeCandidate = nil
        state = .idle
    }

    public static func suppressionKey(contextKey: String, version: Int) -> String {
        "\(contextKey)#v\(version)"
    }
}
