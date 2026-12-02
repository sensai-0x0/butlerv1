import ButlerCore
import Foundation

/// Performs `goals.export_document` (guided-goals G4.5, G5.5) after the user approved the preview.
/// Writes a new Markdown file inside an authorized folder and never overwrites: an existing file
/// with identical content is the same export (idempotent); any other existing file is refused.
/// Undo is deleting the created file, so no rollback snapshot of prior content is needed.
public actor GoalDocumentExporter {
    public enum ExportError: Error, Equatable, Sendable {
        case nothingToExport
        case notAuthorized
        case fileExists
        case writeFailed
    }

    public struct Receipt: Equatable, Sendable {
        public let path: String
        public let idempotencyKey: String
        public let alreadyExported: Bool
    }

    private let validator: SafeValidator
    private let fileSystem: FileSystemPort
    private let authorizedFolders: @Sendable () async -> [String]

    public init(
        validator: SafeValidator = SafeValidator(),
        fileSystem: FileSystemPort = LocalFileSystem(),
        authorizedFolders: @escaping @Sendable () async -> [String]
    ) {
        self.validator = validator
        self.fileSystem = fileSystem
        self.authorizedFolders = authorizedFolders
    }

    /// File name from the goal and document titles; path separators and dots are neutralised.
    public static func fileName(goalTitle: String, documentName: String) -> String {
        let raw = "\(goalTitle) - \(documentName)"
        let safe = raw.map { ch -> Character in ch == "/" || ch == ":" || ch == "\\" ? "-" : ch }
        let trimmed = String(safe).trimmingCharacters(in: CharacterSet(charactersIn: ". ")).prefix(120)
        return (trimmed.isEmpty ? "Butler goal" : String(trimmed)) + ".md"
    }

    public func export(
        markdown: String?, goalID: String, documentID: String, version: Int,
        fileName: String, folder: String
    ) async -> Result<Receipt, ExportError> {
        guard let markdown, !markdown.isEmpty else { return .failure(.nothingToExport) }
        let key = ToolRegistry.makeIdempotencyKey(taskID: goalID, targetRecord: "\(documentID)@\(version)",
                                                  operation: "goals.export_document")
        let target = URL(fileURLWithPath: folder).appendingPathComponent(fileName).path
        let verified: String
        do {
            verified = try validator.validateNewFilePath(target, within: await authorizedFolders())
        } catch {
            return .failure(.notAuthorized)
        }
        if fileSystem.fileExists(at: verified) {
            let existing = try? fileSystem.readText(at: verified)
            return existing == markdown
                ? .success(Receipt(path: verified, idempotencyKey: key, alreadyExported: true))
                : .failure(.fileExists)
        }
        do {
            try fileSystem.writeText(markdown, to: verified)
            return .success(Receipt(path: verified, idempotencyKey: key, alreadyExported: false))
        } catch {
            return .failure(.writeFailed)
        }
    }
}

/// Folders the user picked in the export panel this session. Picking a folder is the grant;
/// SafeValidator still checks containment, traversal, and symlinks on every write.
public actor ExportFolderGrants {
    private var folders: [String] = []
    public init() {}
    public func grant(_ folder: String) {
        if !folders.contains(folder) { folders.append(folder) }
    }
    public func list() -> [String] { folders }
}
