import ButlerCore
import Foundation

/// Plain-language copy and status styling for Guided Goals. Pure, so it is tested without UI.
/// Status is always icon + text, never colour alone (G6.7).
enum GoalPresentation {
    struct Status: Equatable {
        let title: String
        let systemName: String
        let tone: ButlerStatusTone
    }

    static func status(_ state: StageDisplayState) -> Status {
        switch state {
        case .blocked: Status(title: "Waiting", systemName: "hourglass", tone: .neutral)
        case .ready: Status(title: "Ready to start", systemName: "play.circle", tone: .active)
        case .inProgress: Status(title: "In progress", systemName: "pencil.circle", tone: .active)
        case .awaitingReview: Status(title: "Needs your review", systemName: "hand.raised", tone: .warning)
        case .approved: Status(title: "Approved", systemName: "checkmark.seal", tone: .success)
        case .stale: Status(title: "May need updating", systemName: "exclamationmark.arrow.circlepath", tone: .warning)
        case .skipped: Status(title: "Not in plan", systemName: "minus.circle", tone: .neutral)
        }
    }

    static func documentStatus(_ status: DocumentStatus) -> Status {
        switch status {
        case .notStarted: Status(title: "Not started", systemName: "doc", tone: .neutral)
        case .draft: Status(title: "Draft", systemName: "doc.text", tone: .active)
        case .awaitingReview: Status(title: "Needs your review", systemName: "hand.raised", tone: .warning)
        case .approved: Status(title: "Approved", systemName: "checkmark.seal", tone: .success)
        case .mayNeedUpdating: Status(title: "May need updating", systemName: "exclamationmark.arrow.circlepath", tone: .warning)
        case .notInPlan: Status(title: "Not in plan", systemName: "minus.circle", tone: .neutral)
        }
    }

    static func phase(_ phase: GoalPhase) -> Status {
        switch phase {
        case .discovery: Status(title: "Answering questions", systemName: "questionmark.bubble", tone: .active)
        case .planProposed: Status(title: "Plan to approve", systemName: "hand.raised", tone: .warning)
        case .active: Status(title: "In progress", systemName: "flag", tone: .active)
        case .completed: Status(title: "Complete", systemName: "flag.checkered", tone: .success)
        }
    }

    static func provenance(_ provenance: Provenance) -> String { DocumentExport.label(for: provenance) }

    static func capability(_ capability: GoalCapability) -> String {
        switch capability {
        case .userInput, .questionnaire: "You do this"
        case .templateFill: "Butler fills a template"
        case .checklist: "Butler makes a checklist"
        case .draftSection: "Butler drafts on this Mac"
        case .summariseSources: "Butler summarises your material"
        case .reconcileDocuments: "Butler checks the documents agree"
        }
    }

    static func decision(_ decision: GoalDecision, blueprint: GoalBlueprint) -> String {
        switch decision {
        case let .answerRequired(id): "Answer: \(blueprint.question(id)?.prompt ?? id)"
        case .approvePlan: "Approve the proposed plan"
        case let .confirmAssumption(id): "Confirm your assumption: \(blueprint.question(id)?.prompt ?? id)"
        case let .reviewStage(id): "Review \(blueprint.stage(id)?.name ?? id)"
        case let .revisitStale(id): "Revisit \(blueprint.stage(id)?.name ?? id): an input changed"
        }
    }

    static func issue(_ issue: DocumentChecks.Issue, blueprint: GoalBlueprint?) -> String {
        func doc(_ id: String) -> String { blueprint?.document(id)?.name ?? id }
        func section(_ docID: String, _ id: String) -> String {
            blueprint?.document(docID)?.sections.first { $0.id == id }?.title ?? id
        }
        switch issue {
        case let .missingDocument(d): return "\(doc(d)) has no draft yet."
        case let .missingSection(d, s): return "\(doc(d)): “\(section(d, s))” is empty."
        case let .unconfirmedSection(d, s): return "\(doc(d)): confirm or edit “\(section(d, s))”."
        case let .figureMismatch(label, _, values):
            return "“\(label)” differs between documents (\(values.joined(separator: " vs ")))."
        }
    }

    /// User-facing error copy. Never includes paths, content, or internal identifiers.
    static func message(for error: GoalCoordinatorError, blueprint: GoalBlueprint?) -> String {
        switch error {
        case .goalNotFound: return "That goal is no longer on this Mac."
        case .blueprintNotFound: return "This goal's blueprint isn't available in this version of Butler."
        case .storage: return "Butler couldn't save that change. Nothing was lost; try again."
        case let .stageNotEditable(id): return "\(blueprint?.stage(id)?.name ?? "That stage") isn't open for changes."
        case let .documentsNotReady(issues):
            let first = issues.first.map { issue($0, blueprint: blueprint) } ?? ""
            return "Not ready to approve. \(first)"
        case let .version(versionError):
            switch versionError {
            case .unchanged: return "Nothing changed."
            case .emptySection: return "A section can't be empty."
            case .sectionTooLong: return "That section is too long."
            case .noVersion: return "Draft the document first."
            case .unknownSection: return "That section isn't part of this document."
            }
        case let .capability(capabilityError):
            switch capabilityError {
            case .manualOnly: return "This task is yours to do. Write it in the document below."
            case .unavailable: return "The on-device model isn't available, so write this section yourself."
            case .timedOut: return "Drafting took too long and was stopped. Try again or write it yourself."
            case .cancelled: return "Drafting was cancelled."
            case .invalidOutput: return "Butler's draft didn't meet the document's rules, so it wasn't kept."
            case .failed: return "Drafting failed. Try again or write it yourself."
            }
        case let .transition(transitionError):
            return message(for: transitionError, blueprint: blueprint)
        }
    }

    static func message(for error: GoalTransitionError, blueprint: GoalBlueprint?) -> String {
        func stage(_ id: String) -> String { blueprint?.stage(id)?.name ?? id }
        switch error {
        case let .missingRequiredAnswers(ids): return "Answer \(ids.count == 1 ? "1 required question" : "\(ids.count) required questions") first."
        case let .notReady(id, waiting): return "\(stage(id)) is waiting on \(waiting.map(stage).joined(separator: ", "))."
        case .professionalReviewNotAcknowledged: return "Confirm you'll get qualified advice on this stage before approving."
        case let .unconfirmedAssumptions(ids): return "Confirm \(ids.count == 1 ? "the assumption" : "the assumptions") this stage relies on first."
        case let .revisionLimitReached(max): return "This stage has been reopened \(max) times, the most this blueprint allows."
        case let .notRemovable(id): return "\(stage(id)) feeds later stages, so it can't be removed."
        case .staleGeneration: return "Something changed while Butler was working, so that draft wasn't kept."
        case let .invalidAnswer(answerError):
            switch answerError {
            case .notAChoice: return "Pick one of the listed options."
            case .notANumber: return "Enter a number."
            case .notADate: return "Enter a date as YYYY-MM-DD."
            case .empty: return "Enter an answer, or choose Answer later."
            case let .tooLong(max): return "Keep it under \(max) characters."
            case .unknownQuestion, .modelCannotAnswer: return "That answer couldn't be saved."
            }
        case .invalidTitle: return "Give the goal a name of up to 120 characters."
        case .wrongPhase, .illegalTransition, .unknownStage, .stageNotInPlan, .blueprintMismatch:
            return "That step isn't available right now."
        }
    }

    // MARK: Discovery copy (UX review: the action records the user's text as an assumption)

    static let saveAsAssumption = "Save as assumption"
    static let discoverySubtitle = "Answer what you know. Defer the rest, or save a best guess as an assumption and confirm it later."
    static let assumptionExplanation = "An assumption is your best guess. You confirm it before work that depends on it is approved."
    static let fileExplanation = "Answer from one plain text or Markdown file you choose. Only that file is read."
    static let reuseExplanation = "Copies your confirmed answers as assumptions. You confirm each one before work relies on it."

    /// Shown as text, not a tooltip, so keyboard and VoiceOver users see it before changing an answer.
    static func answerImpact(questionID: String, workspace: GoalWorkspace) -> String {
        DocumentImpact.preview(of: .answer(questionID), plan: workspace.goal.plan, blueprint: workspace.blueprint)
            .map { $0 + ". They'll be marked as needing an update." }
            ?? "No documents depend on this answer."
    }

    /// A question field follows a changed answer (e.g. reused from a finished goal) unless the user
    /// has typed something of their own since the last saved value.
    static func syncedDraft(draft: String, previous: String?, incoming: String?) -> String {
        let untouched = draft == (previous ?? "")
        return untouched ? (incoming ?? "") : draft
    }
}
