import Foundation

/// Typed payloads for butler-bridge messages added for Chrome ⇄ Mac sync.
/// Mirrors `core/chrome/workflow-mirror/src/contracts/bridge.ts` (Zod); keep the limits identical.
public enum BridgePayloadError: Error, Equatable, Sendable {
    case malformed
    case outOfBounds(String)
}

/// `hello_ack` / `consent_update`. Mac-owned consent; every field optional for partial changes.
public struct ConsentPayload: Sendable, Codable, Equatable {
    public var enabled: Bool?
    public var learningEnabled: Bool?
    public var consentGeneration: Int?

    public init(enabled: Bool? = nil, learningEnabled: Bool? = nil, consentGeneration: Int? = nil) {
        self.enabled = enabled
        self.learningEnabled = learningEnabled
        self.consentGeneration = consentGeneration
    }

    public func validated() throws -> ConsentPayload {
        if let consentGeneration, consentGeneration < 0 { throw BridgePayloadError.outOfBounds("consentGeneration") }
        return self
    }
}

public struct ChromeRunWorkflow: Sendable, Codable, Equatable {
    public var id: String
    public var name: String
    public var confidence: Double

    public init(id: String, name: String, confidence: Double) {
        self.id = id
        self.name = name
        self.confidence = confidence
    }
}

/// One run of related browsing, named when the recognizer is confident.
public struct ChromeRun: Sendable, Codable, Equatable, Identifiable {
    public var id: String { "\(startedAt)" }
    public var startedAt: Int64
    public var endedAt: Int64
    public var live: Bool
    public var stepCount: Int
    public var sites: [String]
    public var workflow: ChromeRunWorkflow?

    public init(startedAt: Int64, endedAt: Int64, live: Bool, stepCount: Int, sites: [String], workflow: ChromeRunWorkflow?) {
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.live = live
        self.stepCount = stepCount
        self.sites = sites
        self.workflow = workflow
    }
}

/// `activity_sync` (Chrome → Mac). Held in memory only; never persisted.
public struct ChromeActivity: Sendable, Codable, Equatable {
    public enum Mode: String, Sendable, Codable, Equatable {
        case listening
        case building
    }

    public var revision: Int
    public var enabled: Bool
    public var mode: Mode
    public var recordingSteps: Int
    public var runs: [ChromeRun]

    public init(revision: Int, enabled: Bool, mode: Mode, recordingSteps: Int, runs: [ChromeRun]) {
        self.revision = revision
        self.enabled = enabled
        self.mode = mode
        self.recordingSteps = recordingSteps
        self.runs = runs
    }

    public static let maxRuns = 8
    public static let maxSitesPerRun = 8

    public func validated() throws -> ChromeActivity {
        guard revision >= 0, recordingSteps >= 0 else { throw BridgePayloadError.outOfBounds("counts") }
        guard runs.count <= Self.maxRuns else { throw BridgePayloadError.outOfBounds("runs") }
        for run in runs {
            guard run.stepCount >= 1, run.sites.count <= Self.maxSitesPerRun else {
                throw BridgePayloadError.outOfBounds("run")
            }
            if let wf = run.workflow, !(0...1).contains(wf.confidence) {
                throw BridgePayloadError.outOfBounds("confidence")
            }
        }
        return self
    }
}

public struct ChromeSavedStep: Sendable, Codable, Equatable {
    public enum Kind: String, Sendable, Codable, Equatable {
        case visit
        case click
        case switchTab = "switch-tab"
        case switchWindow = "switch-window"
    }

    public var kind: Kind
    public var site: String
    public var place: String

    public init(kind: Kind, site: String, place: String) {
        self.kind = kind
        self.site = site
        self.place = place
    }
}

/// `workflow_saved` (Chrome → Mac). The Mac owns the workflow library.
public struct ChromeSavedWorkflow: Sendable, Codable, Equatable {
    public var draftId: String
    public var name: String
    public var recognizedWorkflowId: String?
    public var createdAtMs: Int64
    public var steps: [ChromeSavedStep]

    public init(draftId: String, name: String, recognizedWorkflowId: String?, createdAtMs: Int64, steps: [ChromeSavedStep]) {
        self.draftId = draftId
        self.name = name
        self.recognizedWorkflowId = recognizedWorkflowId
        self.createdAtMs = createdAtMs
        self.steps = steps
    }

    public static let maxSteps = 40
    public static let maxNameLength = 60

    public func validated() throws -> ChromeSavedWorkflow {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !draftId.isEmpty else { throw BridgePayloadError.outOfBounds("draftId") }
        guard !trimmed.isEmpty, trimmed.count <= Self.maxNameLength else { throw BridgePayloadError.outOfBounds("name") }
        guard (1...Self.maxSteps).contains(steps.count) else { throw BridgePayloadError.outOfBounds("steps") }
        guard steps.allSatisfy({ !$0.site.isEmpty && $0.site.count <= 40 && !$0.place.isEmpty && $0.place.count <= 80 }) else {
            throw BridgePayloadError.outOfBounds("step")
        }
        var copy = self
        copy.name = trimmed
        return copy
    }

    /// Library id is derived from the draft id, so resending the same draft is an idempotent upsert.
    public var libraryWorkflowID: String { "wf_chrome_\(draftId)" }

    public func asWorkflow() -> Workflow {
        Workflow(
            workflowID: libraryWorkflowID,
            name: name,
            trigger: "Recorded in Chrome",
            steps: steps.enumerated().map { index, step in
                PlanStep(
                    stepID: "step_\(index + 1)",
                    tool: "browser.\(step.kind.rawValue)",
                    purpose: step.place,
                    riskLevel: .read,
                    approvalRequired: false
                )
            },
            requiredPermissions: [],
            confidence: 1.0,
            usageCount: 0,
            createdFrom: .userSaved
        )
    }
}

/// `workflow_ack` (Mac → Chrome). The Mac builds it; typed here so its shape is tested too.
public struct WorkflowAckPayload: Sendable, Codable, Equatable {
    public enum Status: String, Sendable, Codable, Equatable {
        case saved
        case rejected
    }

    public var draftId: String
    public var status: Status

    public init(draftId: String, status: Status) {
        self.draftId = draftId
        self.status = status
    }

    public func validated() throws -> WorkflowAckPayload {
        guard !draftId.isEmpty else { throw BridgePayloadError.outOfBounds("draftId") }
        return self
    }

    public var jsonPayload: [String: JSONValue] {
        ["draftId": .string(draftId), "status": .string(status.rawValue)]
    }
}

extension WorkflowAckPayload: StrictBridgePayload {
    public static let allowedKeys: [String: Set<String>] = ["": ["draftId", "status"]]
}

/// Payloads whose shape is closed: unknown keys are rejected, matching Zod `.strict()` and
/// `additionalProperties: false` in shared/bridge/payloads. Without this, Swift's `Codable`
/// would silently accept an extra field (for example a smuggled `url`) that Chrome refuses.
public protocol StrictBridgePayload: Decodable {
    /// Allowed keys at each object path. "" is the top level; "runs[]" is each element of `runs`.
    static var allowedKeys: [String: Set<String>] { get }
}

extension ConsentPayload: StrictBridgePayload {
    public static let allowedKeys: [String: Set<String>] = ["": ["enabled", "learningEnabled", "consentGeneration"]]
}

extension ChromeActivity: StrictBridgePayload {
    public static let allowedKeys: [String: Set<String>] = [
        "": ["revision", "enabled", "mode", "recordingSteps", "runs"],
        "runs[]": ["startedAt", "endedAt", "live", "stepCount", "sites", "workflow"],
        "runs[].workflow": ["id", "name", "confidence"]
    ]
}

extension ChromeSavedWorkflow: StrictBridgePayload {
    public static let allowedKeys: [String: Set<String>] = [
        "": ["draftId", "name", "recognizedWorkflowId", "createdAtMs", "steps"],
        "steps[]": ["kind", "site", "place"]
    ]
}

public enum BridgePayloadCodec {
    /// Decodes a bridge `payload` object into a typed struct via its JSON form.
    public static func decode<T: Decodable>(_ type: T.Type, from payload: [String: JSONValue]) throws -> T {
        if let strict = T.self as? StrictBridgePayload.Type {
            try rejectUnknownKeys(.object(payload), path: "", allowed: strict.allowedKeys)
        }
        do {
            let data = try JSONEncoder().encode(payload)
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw BridgePayloadError.malformed
        }
    }

    private static func rejectUnknownKeys(_ value: JSONValue, path: String, allowed: [String: Set<String>]) throws {
        switch value {
        case let .object(fields):
            guard let keys = allowed[path] else { return }
            if let unknown = fields.keys.first(where: { !keys.contains($0) }) {
                throw BridgePayloadError.outOfBounds("unknown field \(path.isEmpty ? unknown : "\(path).\(unknown)")")
            }
            for (key, child) in fields {
                try rejectUnknownKeys(child, path: path.isEmpty ? key : "\(path).\(key)", allowed: allowed)
            }
        case let .array(items):
            for item in items {
                try rejectUnknownKeys(item, path: "\(path)[]", allowed: allowed)
            }
        default:
            return
        }
    }
}
