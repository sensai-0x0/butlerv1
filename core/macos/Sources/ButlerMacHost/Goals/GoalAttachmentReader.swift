import ButlerCore
import Foundation

/// Reads one file the user picked to answer a discovery question (guided-goals G2.3.3).
/// The pick is the permission: only that file, only plain text or Markdown, never a directory scan.
public struct GoalAttachmentReader: Sendable {
    public enum ReadError: Error, Equatable, Sendable {
        case unsupportedType
        case notReadable
        case tooLarge
        case empty
    }

    public static let allowedExtensions: Set<String> = ["md", "markdown", "txt", "text"]
    public static let maxBytes = 64 * 1024

    private let validator: SafeValidator
    private let fileSystem: FileSystemPort

    public init(validator: SafeValidator = SafeValidator(), fileSystem: FileSystemPort = LocalFileSystem()) {
        self.validator = validator
        self.fileSystem = fileSystem
    }

    /// Text for a long-text answer: regular file only (symlinks resolved and contained), within size
    /// and answer-length limits.
    public func read(_ url: URL) -> Result<String, ReadError> {
        guard Self.allowedExtensions.contains(url.pathExtension.lowercased()) else { return .failure(.unsupportedType) }
        let folder = url.deletingLastPathComponent().path
        guard let verified = try? validator.validateFilePath(url.path, within: [folder]) else {
            return .failure(.notReadable)
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: verified)[.size] as? Int) ?? Int.max
        guard size <= Self.maxBytes else { return .failure(.tooLarge) }
        guard let text = try? fileSystem.readText(at: verified) else { return .failure(.notReadable) }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.empty) }
        guard trimmed.count <= GoalDiscovery.maxLongTextLength else { return .failure(.tooLarge) }
        return .success(trimmed)
    }
}
