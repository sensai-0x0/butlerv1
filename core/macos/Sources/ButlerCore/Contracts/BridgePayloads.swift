import Foundation

// MARK: - activity_sync (Chrome → Mac)
//
// A revisioned snapshot of what Butler sees in Chrome: runs of related browsing, each named
// when the workflow recognizer is confident. Site and workflow names only, never URLs.
// Mirrors shared/bridge/payloads/ActivitySync.schema.json and ActivitySyncPayloadSchema (Zod).
// The Mac holds it in memory only.

public struct ChromeRunWorkflow: Sendable, Codable, Equatable {
    public var id: String
    public var name: String
    public var confidence: Double

    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, name, confidence
    }

    public init(id: String, name: String, confidence: Double) {
        self.id = id
        self.name = name
        self.confidence = confidence
    }

    public init(from decoder: Decoder) throws {
        try rejectUnknownKeys(in: decoder, allowed: Set(CodingKeys.allCases.map(\.rawValue)), context: "ChromeRunWorkflow")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        confidence = try c.decode(Double.self, forKey: .confidence)
        guard (0...1).contains(confidence) else {
            throw DecodingError.dataCorruptedError(forKey: .confidence, in: c, debugDescription: "confidence must be within 0...1")
        }
    }
}

/// One run of related browsing.
public struct ChromeRun: Sendable, Codable, Equatable, Identifiable {
    public var id: String { "\(startedAt)" }
    public var startedAt: Int64
    public var endedAt: Int64
    public var live: Bool
    public var stepCount: Int
    public var sites: [String]
    public var workflow: ChromeRunWorkflow?

    public static let maxSites = 8

    enum CodingKeys: String, CodingKey, CaseIterable {
        case startedAt, endedAt, live, stepCount, sites, workflow
    }

    public init(startedAt: Int64, endedAt: Int64, live: Bool, stepCount: Int, sites: [String], workflow: ChromeRunWorkflow?) {
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.live = live
        self.stepCount = stepCount
        self.sites = sites
        self.workflow = workflow
    }

    public init(from decoder: Decoder) throws {
        try rejectUnknownKeys(in: decoder, allowed: Set(CodingKeys.allCases.map(\.rawValue)), context: "ChromeRun")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        startedAt = try c.decode(Int64.self, forKey: .startedAt)
        endedAt = try c.decode(Int64.self, forKey: .endedAt)
        live = try c.decode(Bool.self, forKey: .live)
        stepCount = try c.decode(Int.self, forKey: .stepCount)
        sites = try c.decode([String].self, forKey: .sites)
        // Required key, nullable value: a run that matches no workflow sends `null`.
        guard c.contains(.workflow) else {
            throw DecodingError.keyNotFound(CodingKeys.workflow, .init(codingPath: c.codingPath, debugDescription: "workflow is required (may be null)"))
        }
        workflow = try c.decodeIfPresent(ChromeRunWorkflow.self, forKey: .workflow)
        guard startedAt >= 0, endedAt >= 0, stepCount >= 1, sites.count <= Self.maxSites else {
            throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath, debugDescription: "ChromeRun out of bounds"))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(startedAt, forKey: .startedAt)
        try c.encode(endedAt, forKey: .endedAt)
        try c.encode(live, forKey: .live)
        try c.encode(stepCount, forKey: .stepCount)
        try c.encode(sites, forKey: .sites)
        try c.encode(workflow, forKey: .workflow)
    }
}

public struct ActivitySyncPayload: Sendable, Codable, Equatable {
    public enum Mode: String, Sendable, Codable, Equatable {
        case listening
        case building
    }

    /// Increases within one Chrome session; the Mac drops anything not newer and resets on `hello`.
    public var revision: Int
    public var enabled: Bool
    public var mode: Mode
    public var recordingSteps: Int
    public var runs: [ChromeRun]

    public static let maxRuns = 8

    enum CodingKeys: String, CodingKey, CaseIterable {
        case revision, enabled, mode, recordingSteps, runs
    }

    public init(revision: Int, enabled: Bool, mode: Mode, recordingSteps: Int, runs: [ChromeRun]) {
        self.revision = revision
        self.enabled = enabled
        self.mode = mode
        self.recordingSteps = recordingSteps
        self.runs = runs
    }

    public init(from decoder: Decoder) throws {
        try rejectUnknownKeys(in: decoder, allowed: Set(CodingKeys.allCases.map(\.rawValue)), context: "ActivitySyncPayload")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        revision = try c.decode(Int.self, forKey: .revision)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        mode = try c.decode(Mode.self, forKey: .mode)
        recordingSteps = try c.decode(Int.self, forKey: .recordingSteps)
        runs = try c.decode([ChromeRun].self, forKey: .runs)
        guard revision >= 0, recordingSteps >= 0, runs.count <= Self.maxRuns else {
            throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath, debugDescription: "ActivitySyncPayload out of bounds"))
        }
    }
}
