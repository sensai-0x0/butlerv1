import ButlerCore
@testable import ButlerIntelligenceHost
@testable import ButlerMacHostKit
import LocalAuthentication
import Testing

/// The review sheet speaks plainly (S9 UX review): every failure maps to copy with a next step, never to a raw error
/// or the Supervisor's own text, and a cancelled Touch ID is not an error at all.
@Suite struct SupervisorReviewCopyTests {
    @Test func failuresNeverShowRawOrSupervisorText() {
        let governor: [SupervisorGovernor.Failure] = [
            .notAwaitingApproval, .repoProposal, .noPassingExperiment, .noApprovalKey, .notConnected,
            .authenticationUnavailable, .nothingToRollBack, .runtimeNotReady, .draftedForAnotherSetup,
            .candidateDoesNotMatch, .outsideItsScope, .recordRefused("internal detail from the supervisor"),
        ]
        let failures: [Error] = governor + [
            SupervisorClientError.refused(code: "conflict", message: "server text"), SupervisorClientError.timeout,
            LAError(.biometryLockout),
        ]
        let shown = failures.map(SupervisorDecisionError.describe)
        for text in shown {
            #expect(!text.contains("supervisor") || text.contains("Supervisor"))  // no raw enum or server words
            #expect(!text.contains("server text") && !text.contains("internal detail") && !text.contains("Failure"))
        }
        #expect(SupervisorDecisionError.describe(SupervisorGovernor.Failure.candidateDoesNotMatch)
                == ButlerCopy.supervisorErrorCandidate)
        #expect(SupervisorDecisionError.describe(SupervisorClientError.timeout) == ButlerCopy.supervisorErrorGeneric)
    }

    @Test func everyAutonomyModeIsExplained() {
        let texts = SupervisorController.Autonomy.allCases.map(SupervisorSettingsCard.explanation)
        #expect(Set(texts).count == SupervisorController.Autonomy.allCases.count)
        #expect(texts.allSatisfy { !$0.isEmpty && $0.hasSuffix(".") })
        #expect(SupervisorSettingsCard.explanation(.governed).contains("undo"))
    }

    @Test func cancellingTouchIDIsQuiet() {
        #expect(SupervisorDecisionError.isCancelled(LAError(.userCancel)))
        #expect(SupervisorDecisionError.isCancelled(LAError(.systemCancel)))
        #expect(!SupervisorDecisionError.isCancelled(LAError(.authenticationFailed)))
        #expect(!SupervisorDecisionError.isCancelled(SupervisorGovernor.Failure.notConnected))
    }

    @Test func evidenceLabelsArePlain() {
        #expect(SupervisorDecisionError.evidence("observed") == ButlerCopy.supervisorEvidenceObserved)
        #expect(SupervisorDecisionError.evidence("anything-else") == ButlerCopy.supervisorEvidenceHypothesis)
        #expect(SupervisorDecisionError.finding("substantiated") == ButlerCopy.supervisorFindingSubstantiated)
        #expect(SupervisorDecisionError.finding("investigating") == nil)
    }
}
