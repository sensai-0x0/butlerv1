import AppKit
import ButlerCore
import Foundation

/// Default local filesystem adapter backed by Foundation.
public struct LocalFileSystem: FileSystemPort {
    public init() {}

    public func fileExists(at path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }

    public func isRegularFile(at path: String) -> Bool {
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
        return exists && !isDir.boolValue
    }

    public func canonicalRealPath(of path: String) throws -> String {
        guard let cString = realpath(path, nil) else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        defer { free(cString) }
        return String(cString: cString)
    }

    public func readText(at path: String) throws -> String {
        try String(contentsOfFile: path, encoding: .utf8)
    }

    public func writeText(_ text: String, to path: String) throws {
        try text.write(toFile: path, atomically: true, encoding: .utf8)
    }
}

/// Enforces canonical `realpath` containment within user-authorized roots and allow-listed URLs.
public struct SafeValidator: Sendable {
    public enum ValidationError: Error, Sendable, Equatable {
        case emptyPath
        case traversalDetected
        case outsideAuthorizedRoots
        case notRegularFile
        case invalidURLScheme
    }

    private let fileSystem: FileSystemPort

    public init(fileSystem: FileSystemPort = LocalFileSystem()) {
        self.fileSystem = fileSystem
    }

    /// Resolves canonical `realpath` and verifies strict component prefix containment inside `authorizedRoots`.
    public func validateFilePath(_ rawPath: String, within authorizedRoots: [String]) throws -> String {
        guard !rawPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ValidationError.emptyPath
        }
        if rawPath.split(separator: "/").contains("..") {
            throw ValidationError.traversalDetected
        }

        let canonicalTarget = try fileSystem.canonicalRealPath(of: rawPath)
        guard fileSystem.isRegularFile(at: canonicalTarget) else {
            throw ValidationError.notRegularFile
        }

        let targetComponents = URL(fileURLWithPath: canonicalTarget).standardized.pathComponents
        let isContained = authorizedRoots.contains { root in
            guard let canonicalRoot = try? fileSystem.canonicalRealPath(of: root) else { return false }
            let rootComponents = URL(fileURLWithPath: canonicalRoot).standardized.pathComponents
            return targetComponents.count >= rootComponents.count
                && Array(targetComponents.prefix(rootComponents.count)) == rootComponents
        }

        guard isContained else {
            throw ValidationError.outsideAuthorizedRoots
        }
        return canonicalTarget
    }

    /// Validates that a new file creation path stays inside an authorized root (even before the file exists).
    public func validateNewFilePath(_ rawPath: String, within authorizedRoots: [String]) throws -> String {
        guard !rawPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ValidationError.emptyPath
        }
        if rawPath.split(separator: "/").contains("..") {
            throw ValidationError.traversalDetected
        }
        let parentDir = URL(fileURLWithPath: rawPath).deletingLastPathComponent().path
        let fileName = URL(fileURLWithPath: rawPath).lastPathComponent
        let canonicalParent = try fileSystem.canonicalRealPath(of: parentDir)
        let parentComponents = URL(fileURLWithPath: canonicalParent).standardized.pathComponents

        let isContained = authorizedRoots.contains { root in
            guard let canonicalRoot = try? fileSystem.canonicalRealPath(of: root) else { return false }
            let rootComponents = URL(fileURLWithPath: canonicalRoot).standardized.pathComponents
            return parentComponents.count >= rootComponents.count
                && Array(parentComponents.prefix(rootComponents.count)) == rootComponents
        }

        guard isContained else {
            throw ValidationError.outsideAuthorizedRoots
        }
        return URL(fileURLWithPath: canonicalParent).appendingPathComponent(fileName).path
    }

    public func validateURL(_ rawURL: String) throws -> URL {
        guard let url = URL(string: rawURL), let scheme = url.scheme?.lowercased() else {
            throw ValidationError.invalidURLScheme
        }
        if scheme == "https" {
            return url
        }
        if scheme == "http", let host = url.host?.lowercased(), host == "localhost" || host == "127.0.0.1" {
            return url
        }
        throw ValidationError.invalidURLScheme
    }
}

/// Isolated ActionRunner verifying `generation` and canonical safety before and after async checks.
public actor ActionRunner: ActionRunnerPort {
    private let validator: SafeValidator
    private let authorizedRootsProvider: @Sendable () async -> [String]
    private let openFileHandler: @Sendable (URL) async -> Bool

    public init(
        validator: SafeValidator = SafeValidator(),
        authorizedRootsProvider: @escaping @Sendable () async -> [String],
        openFileHandler: @escaping @Sendable (URL) async -> Bool = { url in
            await MainActor.run { NSWorkspace.shared.open(url) }
        }
    ) {
        self.validator = validator
        self.authorizedRootsProvider = authorizedRootsProvider
        self.openFileHandler = openFileHandler
    }

    public func execute(candidate: Candidate, currentGeneration: @Sendable () async -> Int) async -> OpenResult {
        let expectedGen = candidate.source.generation
        if await currentGeneration() != expectedGen {
            return OpenResult(candidateId: candidate.id, generation: expectedGen, status: .staleContext, butlerInitiated: true)
        }

        switch candidate.action {
        case .openExistingFile:
            let roots = await authorizedRootsProvider()
            do {
                let verifiedPath = try validator.validateFilePath(candidate.targetRef, within: roots)
                if await currentGeneration() != expectedGen {
                    return OpenResult(candidateId: candidate.id, generation: expectedGen, status: .staleContext, butlerInitiated: true)
                }
                let ok = await openFileHandler(URL(fileURLWithPath: verifiedPath))
                return OpenResult(
                    candidateId: candidate.id,
                    generation: expectedGen,
                    status: ok ? .opened : .openFailed,
                    butlerInitiated: true
                )
            } catch SafeValidator.ValidationError.notRegularFile {
                return OpenResult(candidateId: candidate.id, generation: expectedGen, status: .missingTarget, butlerInitiated: true)
            } catch {
                return OpenResult(candidateId: candidate.id, generation: expectedGen, status: .rejectedTarget, butlerInitiated: true)
            }

        case .openAllowlistedURL:
            do {
                let url = try validator.validateURL(candidate.targetRef)
                if await currentGeneration() != expectedGen {
                    return OpenResult(candidateId: candidate.id, generation: expectedGen, status: .staleContext, butlerInitiated: true)
                }
                let ok = await openFileHandler(url)
                return OpenResult(
                    candidateId: candidate.id,
                    generation: expectedGen,
                    status: ok ? .opened : .openFailed,
                    butlerInitiated: true
                )
            } catch {
                return OpenResult(candidateId: candidate.id, generation: expectedGen, status: .rejectedTarget, butlerInitiated: true)
            }

        case .openWorkflowConsole, .focusTab, .stageDraft:
            return OpenResult(candidateId: candidate.id, generation: expectedGen, status: .opened, butlerInitiated: true)
        }
    }
}
