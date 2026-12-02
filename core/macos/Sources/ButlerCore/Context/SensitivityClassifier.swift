import Foundation

/// Structural description of the focused element. Never includes the field's value.
public struct ElementTraits: Equatable, Sendable {
    public var role: String
    public var subrole: String?
    public var roleDescription: String?
    public var identifier: String?
    public var placeholder: String?
    public var bundleID: String?

    public init(
        role: String,
        subrole: String? = nil,
        roleDescription: String? = nil,
        identifier: String? = nil,
        placeholder: String? = nil,
        bundleID: String? = nil
    ) {
        self.role = role
        self.subrole = subrole
        self.roleDescription = roleDescription
        self.identifier = identifier
        self.placeholder = placeholder
        self.bundleID = bundleID
    }
}

/// Decides whether a field is private before any text is read (task-uiux 4.4).
public struct SensitivityClassifier: Sendable {
    public static let secureSubrole = "AXSecureTextField"

    /// Password managers and keychain tools: never observed at all.
    public static let deniedBundleIDs: Set<String> = [
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "com.lastpass.LastPass",
        "com.dashlane.Dashlane",
        "com.apple.keychainaccess",
        "com.apple.Passwords",
        "org.keepassxc.keepassxc"
    ]

    private static let sensitiveTerms = [
        "password", "passcode", "passwd", "pin", "card number", "credit card", "cvv", "cvc",
        "security code", "ssn", "social security", "one-time", "otp", "2fa", "verification code",
        "iban", "routing number", "account number", "secret", "private key", "api key", "token"
    ]

    public init() {}

    public func isDeniedApp(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return Self.deniedBundleIDs.contains(bundleID)
    }

    public func isSensitive(_ traits: ElementTraits) -> Bool {
        if isDeniedApp(traits.bundleID) { return true }
        if traits.subrole == Self.secureSubrole { return true }
        let haystack = [traits.roleDescription, traits.identifier, traits.placeholder]
            .compactMap { $0?.lowercased() }
            .joined(separator: " ")
        return Self.sensitiveTerms.contains { term in
            haystack.range(of: "\\b\(NSRegularExpression.escapedPattern(for: term))\\b", options: .regularExpression) != nil
        }
    }
}
