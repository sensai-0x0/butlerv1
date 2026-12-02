import ButlerCore
import Foundation

/// Chrome sync for the console: live activity (`activity_sync`) and recordings that arrived
/// as `workflow_draft`. Activity is held in memory only.
extension ButlerConsoleViewModel {
    public func applyChromeActivity(_ activity: ActivitySyncPayload) {
        chromeActivity = activity
        chromeConnected = true
    }

    /// A workflow recorded in Chrome reached the routine library.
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
}
