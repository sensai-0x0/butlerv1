import Foundation

/// How Butler for Mac and the Chrome extension recognise each other.
/// Mirrors `shared/bridge/identity.json`; `BridgeIdentityTests` keeps the two in sync.
public enum BridgeIdentity {
    /// Native messaging host name the extension connects to.
    public static let nativeHostName = "com.metacogna.butler.bridge"

    /// Pinned by the extension manifest `key`, so dev and prod builds share it.
    public static let chromeExtensionID = "copcmgjiilhjekhdfafomgmflmjddaoj"

    /// The exact string Chrome compares against `allowed_origins`.
    public static var chromeExtensionOrigin: String { origin(forID: chromeExtensionID) }

    private static let idLength = 32
    private static let originPrefix = "chrome-extension://"

    /// Accepts a bare extension ID or a `chrome-extension://<id>[/]` origin, trimmed.
    /// Returns the canonical origin, or nil if the input isn't a Chrome extension ID.
    public static func chromeExtensionOrigin(fromUserInput input: String) -> String? {
        var candidate = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if candidate.hasPrefix(originPrefix) {
            candidate.removeFirst(originPrefix.count)
            if candidate.hasSuffix("/") { candidate.removeLast() }
        }
        return isExtensionID(candidate) ? origin(forID: candidate) : nil
    }

    /// True for a canonical origin such as `chrome-extension://<32 × a–p>/`.
    public static func isChromeExtensionOrigin(_ value: String) -> Bool {
        chromeExtensionOrigin(fromUserInput: value) == value
    }

    private static func isExtensionID(_ value: String) -> Bool {
        value.count == idLength && value.unicodeScalars.allSatisfy { ("a"..."p").contains($0) }
    }

    private static func origin(forID id: String) -> String {
        "\(originPrefix)\(id)/"
    }
}
