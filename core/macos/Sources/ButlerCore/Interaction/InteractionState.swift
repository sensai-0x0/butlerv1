import Foundation

/// The four interaction states from docs/butler-uiux.md ("Core experience model").
/// Pure value type driven by `InteractionReducer`; the UI renders whatever this says.
public enum InteractionState: Equatable, Sendable {
    /// Menu-bar presence only. No overlay.
    case dormant
    /// A supported context is identified, but nothing is shown.
    case aware(ContextObject)
    /// One compact chip is shown near the content.
    case offering(ContextObject, OfferStyle)
    /// The user opened Butler and is acting on a context (or none, for the palette).
    case working(WorkingSession)

    public var context: ContextObject? {
        switch self {
        case .dormant: return nil
        case let .aware(ctx), let .offering(ctx, _): return ctx
        case let .working(session): return session.context
        }
    }
}

/// How the chip presents itself, decided by confidence (task-uiux 4.3).
public enum OfferStyle: Equatable, Sendable {
    /// 0.85+: the suggested action is shown directly.
    case direct(AssistAction)
    /// 0.60–0.84: neutral "Butler can help".
    case neutral
}

public struct WorkingSession: Equatable, Sendable {
    public enum Origin: Equatable, Sendable {
        case chip, hotkey, palette, routine
    }

    public var context: ContextObject?
    public var origin: Origin
    public var result: ResultState

    public init(context: ContextObject?, origin: Origin, result: ResultState = .idle) {
        self.context = context
        self.origin = origin
        self.result = result
    }
}

/// Why the user's attention moved; only some reasons count as a "meaningful trigger".
public enum InteractionTrigger: Equatable, Sendable {
    /// Selection stopped changing for the settle interval.
    case settledSelection
    /// A substantial draft (word count supplied) is in focus.
    case substantialDraft(words: Int)
    /// A routine the user completed manually before was recognised.
    case repeatedRoutine
    /// Plain typing. Never promotes Aware to Offering.
    case typing
}

public enum InteractionEvent: Equatable, Sendable {
    case contextDetected(ContextObject)
    case trigger(InteractionTrigger, ContextObject)
    case openChip
    case hotkey
    case openPalette
    case escape
    case clickOutside
    case contextChanged
    case expired
    case dismiss
    case resultChanged(ResultState)
    case finish
    case pause
    case permissionRevoked
    case sensitiveContentDetected
    case appDisabled
}
