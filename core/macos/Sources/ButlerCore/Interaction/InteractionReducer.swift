import Foundation

/// Confidence bands from docs/butler-uiux.md "Confidence and uncertainty".
public enum ConfidenceBand: Equatable, Sendable {
    case high, medium, low

    public static let highThreshold = 0.85
    public static let mediumThreshold = 0.60

    public init(_ confidence: Double) {
        if confidence >= Self.highThreshold {
            self = .high
        } else if confidence >= Self.mediumThreshold {
            self = .medium
        } else {
            self = .low
        }
    }
}

/// Pure transition function for `InteractionState` (task-uiux 2.1).
/// Suppressed context versions (dismissed by the user) are passed in so the reducer stays pure.
public struct InteractionReducer: Sendable {
    /// Minimum word count for a draft to count as a meaningful trigger.
    public static let substantialDraftWords = 40

    public init() {}

    public func reduce(
        _ state: InteractionState,
        _ event: InteractionEvent,
        suppressed: Set<String> = []
    ) -> InteractionState {
        switch event {
        case .pause, .permissionRevoked, .sensitiveContentDetected, .appDisabled:
            return .dormant
        case let .contextDetected(ctx):
            return detected(state, ctx)
        case let .trigger(trigger, ctx):
            return promote(state, trigger: trigger, context: ctx, suppressed: suppressed)
        case .openChip:
            guard case let .offering(ctx, _) = state else { return state }
            return .working(WorkingSession(context: ctx, origin: .chip))
        case .hotkey:
            return openFromHotkey(state)
        case .openPalette:
            return .working(WorkingSession(context: state.context, origin: .palette))
        case .escape, .clickOutside, .expired, .dismiss, .finish:
            return demote(state)
        case .contextChanged:
            if case .working = state { return state }
            return demote(state)
        case let .resultChanged(result):
            guard case var .working(session) = state else { return state }
            session.result = result
            return .working(session)
        }
    }

    private func detected(_ state: InteractionState, _ ctx: ContextObject) -> InteractionState {
        switch state {
        case .working:
            return state
        case let .offering(current, _) where current.versionKey == ctx.versionKey:
            return state
        default:
            return ctx.isSensitive ? .dormant : .aware(ctx)
        }
    }

    private func promote(
        _ state: InteractionState,
        trigger: InteractionTrigger,
        context ctx: ContextObject,
        suppressed: Set<String>
    ) -> InteractionState {
        if case .working = state { return state }
        guard !ctx.isSensitive else { return .dormant }
        guard isMeaningful(trigger), !suppressed.contains(ctx.versionKey) else { return .aware(ctx) }
        switch ConfidenceBand(ctx.confidence) {
        case .high: return .offering(ctx, .direct(AssistAction.suggested(for: ctx)))
        case .medium: return .offering(ctx, .neutral)
        case .low: return .aware(ctx)
        }
    }

    private func isMeaningful(_ trigger: InteractionTrigger) -> Bool {
        switch trigger {
        case .settledSelection, .repeatedRoutine: return true
        case let .substantialDraft(words): return words >= Self.substantialDraftWords
        case .typing: return false
        }
    }

    private func openFromHotkey(_ state: InteractionState) -> InteractionState {
        switch state {
        case let .offering(ctx, _), let .aware(ctx):
            // The hotkey is explicit intent, so a low-confidence context can still be opened.
            return .working(WorkingSession(context: ctx.isSensitive ? nil : ctx, origin: .hotkey))
        case .dormant:
            return .working(WorkingSession(context: nil, origin: .palette))
        case .working:
            return demote(state)
        }
    }

    private func demote(_ state: InteractionState) -> InteractionState {
        switch state {
        case .dormant: return .dormant
        case let .aware(ctx), let .offering(ctx, _): return .aware(ctx)
        case let .working(session):
            if let ctx = session.context { return .aware(ctx) }
            return .dormant
        }
    }
}
