import ButlerCore
import Foundation

/// Workflow Mirror navigation and Chrome sync. The review pipeline itself (plan, read, diff,
/// approve, reject) lives in ButlerConsoleViewModel and still goes through the ToolRegistry gate.
extension ButlerConsoleViewModel {
    /// Reads the note, extracts facts, checks the schema and builds the field diff in one go.
    public func prepareUpdate() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        await preparePlan()
        await runReadStepsAndBuildDiff()
    }

    public func startReview() {
        reviewPhase = fieldDiffs.isEmpty ? .note : .changes
        open(.review)
    }

    public func applyChromeActivity(_ activity: ActivitySyncPayload) {
        chromeActivity = activity
        chromeConnected = true
    }

    /// A workflow recorded in Chrome reached the library (`workflow_draft`).
    public func workflowArrivedFromChrome(name: String) async {
        statusBanner = "Saved “\(name)” from Chrome"
        savedWorkflows = (try? await store.listWorkflows()) ?? savedWorkflows
    }

    public func refreshBridgeStatus() async {
        guard let bridgeServer else { return }
        bridgeListening = await bridgeServer.isListening
        chromeConnected = await bridgeServer.connectionCount > 0
        if !chromeConnected { chromeActivity = nil }
    }

    public func open(_ next: Screen) {
        actionsOpen = false
        screen = next
    }

    /// Escape peels back one layer: actions, then the current screen. Returns false at Home,
    /// so the panel closes without dismissing the suggestion.
    public func handleEscape() -> Bool {
        if actionsOpen {
            actionsOpen = false
            return true
        }
        if screen != .home {
            screen = .home
            return true
        }
        return false
    }
}
