#if DEBUG
import AppKit
import ButlerCore
import Foundation

/// Design review in DEBUG builds only. `BUTLER_GLASS_FIXTURE=1` shows a sample suggestion so the
/// offer, "Why?" and the enso can be reviewed without a live Chrome connection.
/// `BUTLER_GLASS_SHOW=now|why|ask|routines|goals|chrome|privacy|focus` opens the panel on launch.
@MainActor
enum GlassReview {
    static func apply(to controller: ButlerPanelController, console: ButlerConsoleViewModel,
                      environment: [String: String] = ProcessInfo.processInfo.environment) {
        if environment["BUTLER_GLASS_FIXTURE"] == "1" {
            console.activeCandidate = sampleCandidate()
        }
        guard let show = environment["BUTLER_GLASS_SHOW"] else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            switch show {
            case "why":
                controller.show(.now)
                controller.state.setInspector(true)
            case "ask": controller.show(.ask)
            case "routines": controller.show(.routines)
            case "goals": controller.show(.goals)
            case "chrome": controller.show(.chrome)
            case "privacy": controller.show(.privacy)
            case "focus": controller.show(.now, focus: true)
            default: controller.show(.now)
            }
        }
    }

    static func sampleCandidate() -> Candidate {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        return Candidate(
            id: "review-candidate",
            source: SourceSnapshot(rootKey: "review", contextKey: "review", version: 1, generation: 1, capturedAtMs: now),
            targetRef: "review://client.ts",
            targetSummary: "client.ts",
            targetKind: .existingFile,
            evidence: CandidateEvidence(kind: "usual_next", reason: "You usually go there after saving orders.ts.",
                                        support: 5, sampleSize: 6),
            expiresAtMs: now + 120_000,
            action: .openExistingFile
        )
    }
}
#endif
