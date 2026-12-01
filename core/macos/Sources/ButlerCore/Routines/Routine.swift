import CryptoKit
import Foundation

/// One step of a saved routine. Only steps Butler can do safely and explain exactly.
public enum RoutineStep: Codable, Equatable, Hashable, Sendable {
    case openApp(bundleID: String, name: String)
    case openURL(String)
    case assist(AssistAction)
    case replaceSelection
    case saveNote(title: String)

    public var summary: String {
        switch self {
        case let .openApp(_, name): return "Open \(name)"
        case let .openURL(url): return "Open \(URL(string: url)?.host ?? url)"
        case let .assist(action): return PaletteStep.assist(action).summary
        case .replaceSelection: return PaletteStep.replaceSelection.summary
        case let .saveNote(title): return PaletteStep.saveNote(title: title).summary
        }
    }

    /// Steps that change something outside Butler need confirmation and, for edits in other
    /// apps, the event-control consent (task-uiux 5.2).
    public var modifiesExternalState: Bool {
        switch self {
        case .replaceSelection, .saveNote: return true
        case .openApp, .openURL, .assist: return false
        }
    }

    public var operatesOtherApp: Bool { self == .replaceSelection }
}

public enum RoutineTrigger: Codable, Equatable, Hashable, Sendable {
    /// Offer when this app becomes active.
    case app(bundleID: String, name: String)
    /// Only from the panel or a schedule.
    case manual
}

/// Daily suggestion time. A schedule only offers the routine; it never runs it unattended.
public struct RoutineSchedule: Codable, Equatable, Hashable, Sendable {
    public var hour: Int
    public var minute: Int

    public init(hour: Int, minute: Int) {
        self.hour = min(23, max(0, hour))
        self.minute = min(59, max(0, minute))
    }
}

public struct Routine: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var trigger: RoutineTrigger
    public var steps: [RoutineStep]
    public var schedule: RoutineSchedule?
    /// Times the user completed this manually; must be at least 1 before Butler offers it.
    public var manualCompletions: Int
    /// Scope the user last approved. A different scope forces re-confirmation.
    public var confirmedScopeHash: String?
    public var createdAtMs: Int64
    public var lastRunAtMs: Int64?

    public init(
        id: String = UUID().uuidString,
        name: String,
        trigger: RoutineTrigger,
        steps: [RoutineStep],
        schedule: RoutineSchedule? = nil,
        manualCompletions: Int,
        confirmedScopeHash: String? = nil,
        createdAtMs: Int64,
        lastRunAtMs: Int64? = nil
    ) {
        self.id = id
        self.name = name
        self.trigger = trigger
        self.steps = steps
        self.schedule = schedule
        self.manualCompletions = manualCompletions
        self.confirmedScopeHash = confirmedScopeHash
        self.createdAtMs = createdAtMs
        self.lastRunAtMs = lastRunAtMs
    }

    public var scope: RoutineScope { RoutineScope(self) }
}

/// Exactly which apps, fields and actions a routine touches (docs/butler-uiux.md "Ambient-first").
public struct RoutineScope: Equatable, Sendable {
    public let apps: [String]
    public let fields: [String]
    public let actions: [String]

    public init(_ routine: Routine) {
        var apps = Set<String>()
        if case let .app(_, name) = routine.trigger { apps.insert(name) }
        var fields = Set<String>()
        for step in routine.steps {
            switch step {
            case let .openApp(_, name): apps.insert(name)
            case let .openURL(url): apps.insert(URL(string: url)?.host ?? url)
            case .assist, .replaceSelection: fields.insert("Selected text")
            case .saveNote: apps.insert("Butler notes folder")
            }
        }
        self.apps = apps.sorted()
        self.fields = fields.sorted()
        self.actions = routine.steps.map(\.summary)
    }

    /// Stable fingerprint of the scope. Order of actions matters; app and field order does not.
    public var hash: String {
        let canonical = (["apps:"] + apps + ["fields:"] + fields + ["actions:"] + actions).joined(separator: "\n")
        return SHA256.hash(data: Data(canonical.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
