import ButlerCore
import Foundation

// MARK: - Lessons (ADR-0008)

public enum LessonProposalOutcome: Sendable, Equatable {
    case queued(proposalID: String)
    case duplicate
    case rejected(reason: String)
}

/// Receives model-proposed lessons for the person to approve. Nothing is stored until they do.
public protocol LessonProposalSink: Sendable {
    func propose(_ proposal: RuntimeLessonProposal, proposalID: String) async -> LessonProposalOutcome
}

extension ToolProposalBroker {
    static let lessonTool = "memory.note.propose"

    /// Decodes and bounds-checks `memory.note.propose` arguments; nil when they are not a valid lesson.
    static func lesson(from arguments: [String: JSONValue]) -> RuntimeLessonProposal? {
        guard let data = try? JSONEncoder().encode(JSONValue.object(arguments)),
              let proposal = try? JSONDecoder().decode(RuntimeLessonProposal.self, from: data),
              proposal.isWithinBounds else { return nil }
        return proposal
    }

    static func result(for outcome: LessonProposalOutcome) -> [String: JSONValue] {
        switch outcome {
        case .queued(let id): return result("awaiting_approval", output: ["proposalId": .string(id)])
        case .duplicate: return result("deduplicated")
        case .rejected(let reason): return result("denied", reason: reason)
        }
    }
}

/// Parses `memoryTiers` from `host.memory.search` params: optional, unique, 1–3 searchable tiers.
enum MemoryTierParams {
    static func parse(_ value: JSONValue?) -> Set<MemoryTier>?? {
        guard let value else { return .some(nil) }
        guard case .array(let raw) = value, (1...3).contains(raw.count) else { return nil }
        let tiers = raw.compactMap { $0.stringValue.flatMap(MemoryTier.init(rawValue:)) }
        guard tiers.count == raw.count, Set(tiers).count == tiers.count, tiers.allSatisfy(\.isSearchable) else {
            return nil
        }
        return .some(Set(tiers))
    }
}
