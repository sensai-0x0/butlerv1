import ButlerCore
import CryptoKit
import Foundation
import Security

/// Non-synced macOS Keychain storage (`kSecAttrSynchronizable = false`) for secrets,
/// database encryption key, and fail-closed `consentGeneration` marker.
public actor KeychainService: ConsentStorePort {
    public enum KeychainError: Error, Sendable {
        case unexpectedStatus(OSStatus)
        case encodingError
    }

    private let service: String
    private static let geminiAccount = "butler.gemini.secret"
    private static let dbKeyAccount = "butler.store.aes256"
    private static let consentAccount = "butler.consent.state"

    private struct ConsentMarker: Codable, Sendable {
        var consentGeneration: Int
        var learningEnabled: Bool
    }

    public init(service: String = "com.metacogna.butler") {
        self.service = service
    }

    // MARK: - Secrets & Encryption Key

    public func saveGeminiSecret(_ value: String) throws {
        guard let data = value.data(using: .utf8) else { throw KeychainError.encodingError }
        try writeItem(account: Self.geminiAccount, data: data)
    }

    public func loadGeminiSecret() throws -> String? {
        guard let data = try readItem(account: Self.geminiAccount) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func deleteGeminiSecret() throws {
        try deleteItem(account: Self.geminiAccount)
    }

    public func getOrCreateStorageKey() throws -> SymmetricKey {
        if let data = try readItem(account: Self.dbKeyAccount), data.count == 32 {
            return SymmetricKey(data: data)
        }
        let key = SymmetricKey(size: .bits256)
        let raw = key.withUnsafeBytes { Data($0) }
        try writeItem(account: Self.dbKeyAccount, data: raw)
        return key
    }

    // MARK: - ConsentStorePort (Fail-Closed Non-Synced Marker)

    public func currentConsentGeneration() async -> Int {
        loadConsentMarker()?.consentGeneration ?? 0
    }

    public func isLearningEnabled() async -> Bool {
        // Missing marker must fail closed.
        loadConsentMarker()?.learningEnabled ?? false
    }

    public func setLearningEnabled(_ enabled: Bool) async throws -> Int {
        var marker = loadConsentMarker() ?? ConsentMarker(consentGeneration: 1, learningEnabled: false)
        marker.learningEnabled = enabled
        if !enabled {
            marker.consentGeneration += 1
        }
        let data = try JSONEncoder().encode(marker)
        try writeItem(account: Self.consentAccount, data: data)
        return marker.consentGeneration
    }

    public func incrementConsentGenerationAndPurge() async throws -> Int {
        let current = loadConsentMarker()?.consentGeneration ?? 0
        let next = ConsentMarker(consentGeneration: current + 1, learningEnabled: false)
        let data = try JSONEncoder().encode(next)
        try writeItem(account: Self.consentAccount, data: data)
        return next.consentGeneration
    }

    private func loadConsentMarker() -> ConsentMarker? {
        guard let data = try? readItem(account: Self.consentAccount) else { return nil }
        return try? JSONDecoder().decode(ConsentMarker.self, from: data)
    }

    // MARK: - Security.framework Helpers

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any
        ]
    }

    private func readItem(account: String) throws -> Data? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainError.unexpectedStatus(status)
        }
        return result as? Data
    }

    private func writeItem(account: String, data: Data) throws {
        let query = baseQuery(account: account)
        let updateAttrs: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(query as CFDictionary, updateAttrs as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus != errSecItemNotFound {
            throw KeychainError.unexpectedStatus(updateStatus)
        }

        var insert = query
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(insert as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainError.unexpectedStatus(addStatus)
        }
    }

    private func deleteItem(account: String) throws {
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }
}
