import Foundation

/// The three Phase 1 selection actions (docs/butler-uiux.md "MVP scope").
public enum AssistAction: String, CaseIterable, Codable, Equatable, Sendable {
    case explain, improve, extract

    /// Explain is read-only; the others propose a replacement and need Apply.
    public var modifiesSelection: Bool { self != .explain }

    public var title: String {
        switch self {
        case .explain: return ButlerCopy.actionExplain
        case .improve: return ButlerCopy.actionImprove
        case .extract: return ButlerCopy.actionExtract
        }
    }

    public var accessibilityLabel: String {
        switch self {
        case .explain: return ButlerCopy.actionExplainAccessibility
        case .improve: return ButlerCopy.actionImproveAccessibility
        case .extract: return ButlerCopy.actionExtractAccessibility
        }
    }

    /// The single action shown directly on a high-confidence chip.
    public static func suggested(for ctx: ContextObject) -> AssistAction {
        switch ctx.uiContext.likelyTask {
        case .extract?, .summarize?: return .extract
        case .rewrite?, .emailReply?: return .improve
        default:
            return ctx.textBlock?.role == .editableText ? .improve : .explain
        }
    }
}

/// Progress and result states shared by card and panel (task-uiux 6.4).
public enum ResultState: Equatable, Sendable {
    case idle
    case thinking(AssistAction)
    case ready(AssistResult)
    case applied(AppliedChange)
    case needsInput(question: String)
    case failed(reason: String)
    case restricted(Restriction)
}

public enum Restriction: Equatable, Sendable {
    case accessibilityPermission
    case onDeviceModelUnavailable
    case sensitiveContent
    case appDisabled(app: String)

    public var message: String {
        switch self {
        case .accessibilityPermission: return ButlerCopy.resultRestrictedPermission
        case .onDeviceModelUnavailable: return ButlerCopy.resultRestrictedModel
        case .sensitiveContent: return ButlerCopy.privacySensitiveDetail
        case let .appDisabled(app): return ButlerCopy.menuDontHelpIn(app: app)
        }
    }
}

public struct AssistResult: Equatable, Sendable {
    public var action: AssistAction
    public var original: String
    public var output: String

    public init(action: AssistAction, original: String, output: String) {
        self.action = action
        self.original = original
        self.output = output
    }

    public var diff: [DiffSegment] { WordDiff.diff(original, output) }
}

/// Everything needed to undo an applied change exactly (task-uiux 8.2).
public struct AppliedChange: Equatable, Sendable {
    public var contextVersion: String
    public var originalText: String
    public var originalRange: [Int]
    public var replacement: String
    public var appliedAtMs: Int64

    public init(contextVersion: String, originalText: String, originalRange: [Int], replacement: String, appliedAtMs: Int64) {
        self.contextVersion = contextVersion
        self.originalText = originalText
        self.originalRange = originalRange
        self.replacement = replacement
        self.appliedAtMs = appliedAtMs
    }

    /// The range the replacement occupies after applying, used to undo.
    public var replacementRange: [Int] {
        let start = originalRange.first ?? 0
        return [start, (replacement as NSString).length]
    }
}

/// Persistent, glanceable privacy status (docs/butler-uiux.md "Privacy states").
public enum PrivacyStatus: Equatable, Sendable {
    case localOnly
    case cloud(provider: String)
    case paused
    case sessionOnly
    case sensitive

    public var title: String {
        switch self {
        case .localOnly: return ButlerCopy.privacyLocalOnly
        case .cloud: return ButlerCopy.privacyCloud
        case .paused: return ButlerCopy.privacyPaused
        case .sessionOnly: return ButlerCopy.privacySessionOnly
        case .sensitive: return ButlerCopy.privacySensitive
        }
    }

    public var detail: String {
        switch self {
        case .localOnly: return ButlerCopy.privacyLocalOnlyDetail
        case let .cloud(provider): return ButlerCopy.privacyCloudDetail(provider: provider)
        case .paused: return ButlerCopy.privacyPausedDetail
        case .sessionOnly: return ButlerCopy.privacySessionOnlyDetail
        case .sensitive: return ButlerCopy.privacySensitiveDetail
        }
    }

    /// Whether content may leave the device in this state.
    public var allowsOffDevice: Bool {
        if case .cloud = self { return true }
        return false
    }
}
