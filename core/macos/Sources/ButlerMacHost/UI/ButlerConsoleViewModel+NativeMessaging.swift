import ButlerCore
import Foundation

/// User-facing summary of a native messaging sync. Never includes paths.
public enum NativeMessagingStatusText {
    public static let helperMissing = "Chrome connection unavailable in this build (bridge helper not bundled)."
    public static let noBrowsers = "No Chromium-based browser found. Install Chrome, then reopen Butler."
    public static let invalidExtraID = "That extension ID isn’t valid. Use the 32-letter ID from chrome://extensions."

    public static func summary(_ results: [NativeMessagingInstallResult]) -> String {
        guard !results.isEmpty else { return noBrowsers }
        let failed = results.filter { $0.outcome == .failed }.map(\.browser.name)
        let ready = results.filter { $0.outcome != .failed }.map(\.browser.name)
        if failed.isEmpty {
            return "Chrome connection ready for \(ready.joined(separator: ", "))."
        }
        let readyPart = ready.isEmpty ? "" : "Ready for \(ready.joined(separator: ", ")). "
        return "\(readyPart)Couldn’t set up \(failed.joined(separator: ", ")). Check folder permissions, then choose Repair."
    }
}

extension ButlerConsoleViewModel {
    /// Writes or repairs the bridge manifest for every installed Chromium-family browser.
    /// Runs at launch and from the console's Repair button. The pinned extension is always
    /// allowed; the advanced field can add one more ID (e.g. a side-loaded build).
    public func syncNativeMessagingHosts() async {
        guard let helperPath = NativeMessagingInstaller.bundledHelperPath() else {
            nativeMessagingStatus = NativeMessagingStatusText.helperMissing
            return
        }
        let typed = chromeExtensionID.trimmingCharacters(in: .whitespacesAndNewlines)
        var extraOrigins: [String] = []
        if !typed.isEmpty {
            guard let origin = BridgeIdentity.chromeExtensionOrigin(fromUserInput: typed) else {
                nativeMessagingStatus = NativeMessagingStatusText.invalidExtraID
                return
            }
            extraOrigins = [origin]
        }

        do {
            let results = try NativeMessagingInstaller().sync(helperPath: helperPath, extraOrigins: extraOrigins)
            nativeMessagingStatus = NativeMessagingStatusText.summary(results)
            await recordManifestChanges(results)
        } catch {
            nativeMessagingStatus = NativeMessagingStatusText.helperMissing
        }
    }

    private func recordManifestChanges(_ results: [NativeMessagingInstallResult]) async {
        let changed = results.filter { $0.outcome == .written || $0.outcome == .updated }
        guard !changed.isEmpty else { return }
        let clock = SystemClock()
        try? await store.appendAuditEvent(AuditEvent(
            eventID: UUID().uuidString,
            timestamp: clock.iso8601Now(),
            eventType: "bridge.manifest_installed",
            actor: "butler",
            summary: "Set up Chrome connection for \(changed.count) browser(s)"
        ))
    }
}
