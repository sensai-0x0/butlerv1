import ButlerCore
import Foundation
import os

private let connectorLogger = Logger(subsystem: "com.metacogna.butler", category: "connectors")

// MARK: - Deterministic Mock LLM Client

public struct MockLLMClient: LLMClientPort {
    public init() {}

    public func extractStructuredFacts(noteText: String, sourceID: String) async throws -> StructuredMeetingExtraction {
        let lines = noteText.components(separatedBy: .newlines)

        func findLine(_ predicate: (String) -> Bool) -> (Int, String)? {
            for (idx, line) in lines.enumerated() where predicate(line) {
                return (idx + 1, line.trimmingCharacters(in: .whitespaces))
            }
            return nil
        }

        if noteText.localizedCaseInsensitiveContains("phased rollout")
            && noteText.localizedCaseInsensitiveContains("Ana") {
            let decisionLine = findLine { $0.localizedCaseInsensitiveContains("phased rollout") } ?? (1, "We agreed to use a phased rollout for onboarding.")
            let ownerLine = findLine { $0.localizedCaseInsensitiveContains("Ana") } ?? (2, "Ana owns the rollout plan.")
            let riskLine = findLine { $0.localizedCaseInsensitiveContains("vendor API") } ?? (3, "The vendor API access is still pending.")
            let followUpLine = findLine { $0.localizedCaseInsensitiveContains("follow-up") || $0.localizedCaseInsensitiveContains("tracker") } ?? (5, "We need to update the project tracker and schedule a follow-up.")

            return StructuredMeetingExtraction(
                projectName: "Q3 customer onboarding",
                status: "In progress",
                owner: "Ana",
                dueDate: "2026-12-15",
                decisions: [
                    ExtractedFact(
                        category: "decision",
                        value: "Use phased rollout",
                        sourceSpan: SourceSpan(sourceID: sourceID, lineNumber: decisionLine.0, quotedText: decisionLine.1)
                    )
                ],
                risks: [
                    ExtractedFact(
                        category: "risk",
                        value: "Vendor API access pending",
                        sourceSpan: SourceSpan(sourceID: sourceID, lineNumber: riskLine.0, quotedText: riskLine.1)
                    )
                ],
                actionItems: [
                    ExtractedFact(
                        category: "action_item",
                        value: "Prepare phased rollout plan",
                        sourceSpan: SourceSpan(sourceID: sourceID, lineNumber: ownerLine.0, quotedText: ownerLine.1)
                    ),
                    ExtractedFact(
                        category: "action_item",
                        value: "Follow up on vendor API access",
                        sourceSpan: SourceSpan(sourceID: sourceID, lineNumber: riskLine.0, quotedText: riskLine.1)
                    ),
                    ExtractedFact(
                        category: "action_item",
                        value: "Schedule follow-up meeting",
                        sourceSpan: SourceSpan(sourceID: sourceID, lineNumber: followUpLine.0, quotedText: followUpLine.1)
                    )
                ]
            )
        }

        let firstNonEmpty = findLine { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? (1, noteText)
        return StructuredMeetingExtraction(
            projectName: firstNonEmpty.1.isEmpty ? "Untitled Project" : String(firstNonEmpty.1.prefix(60)),
            status: "In progress",
            owner: nil,
            dueDate: nil,
            decisions: [
                ExtractedFact(
                    category: "decision",
                    value: firstNonEmpty.1,
                    sourceSpan: SourceSpan(sourceID: sourceID, lineNumber: firstNonEmpty.0, quotedText: firstNonEmpty.1)
                )
            ],
            risks: [],
            actionItems: []
        )
    }

    public func summarize(text: String) async throws -> String {
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return lines.prefix(3).joined(separator: " ")
    }

    public func draftProjectUpdate(extraction: StructuredMeetingExtraction, templateHint: String?) async throws -> String {
        let decisions = extraction.decisions.map(\.value).joined(separator: "; ")
        let risks = extraction.risks.map(\.value).joined(separator: "; ")
        let ownerText = extraction.owner.map { " owned by \($0)" } ?? ""
        let dueText = extraction.dueDate.map { " Next milestone is \($0)." } ?? ""
        let riskText = risks.isEmpty ? "" : " Open risk: \(risks)."
        return "\(extraction.projectName) is \(extraction.status.lowercased()) (\(decisions))\(ownerText).\(dueText)\(riskText)"
    }

    public func critiqueDraft(draft: String, extraction: StructuredMeetingExtraction) async throws -> [String] {
        var notes: [String] = []
        if !draft.localizedCaseInsensitiveContains(extraction.projectName) {
            notes.append("Draft should explicitly name project '\(extraction.projectName)'.")
        }
        if let owner = extraction.owner, !draft.localizedCaseInsensitiveContains(owner) {
            notes.append("Draft omits accountable owner '\(owner)'.")
        }
        if !extraction.hasCompleteSourceTraceability {
            notes.append("One or more extracted facts lack a verifiable source span.")
        }
        return notes
    }
}

// MARK: - Gemini API Structured JSON Client

public final class GeminiLLMClient: LLMClientPort {
    public enum GeminiError: Error, Sendable {
        case missingCredentials
        case httpFailure(Int)
        case malformedResponse
        case missingSourceTraceability
    }

    private let keychain: KeychainService
    private let modelName: String
    private let session: URLSession

    public init(keychain: KeychainService, modelName: String = "gemini-2.5-flash", session: URLSession = .shared) {
        self.keychain = keychain
        self.modelName = modelName
        self.session = session
    }

    public func extractStructuredFacts(noteText: String, sourceID: String) async throws -> StructuredMeetingExtraction {
        guard let token = try await keychain.loadGeminiSecret(), !token.isEmpty else {
            throw GeminiError.missingCredentials
        }

        let numberedLines = noteText
            .components(separatedBy: .newlines)
            .enumerated()
            .map { "L\($0.offset + 1): \($0.element)" }
            .joined(separator: "\n")

        let prompt = """
        Extract project update facts strictly from the meeting note below.
        Every decision, risk, and action item MUST include a source_span with source_id "\(sourceID)", exact 1-based line_number, and exact quoted_text from the note.
        Return JSON matching:
        {
          "project_name": string,
          "status": "Not started" | "In progress" | "Blocked" | "Completed",
          "owner": string | null,
          "due_date": "YYYY-MM-DD" | null,
          "decisions": [{"category":"decision","value":string,"source_span":{"source_id":string,"line_number":integer,"quoted_text":string}}],
          "risks": [{"category":"risk","value":string,"source_span":{"source_id":string,"line_number":integer,"quoted_text":string}}],
          "action_items": [{"category":"action_item","value":string,"source_span":{"source_id":string,"line_number":integer,"quoted_text":string}}]
        }

        Meeting note:
        \(numberedLines)
        """

        let rawJSON = try await generateJSON(prompt: prompt, bearerToken: token)
        let data = Data(rawJSON.utf8)
        let decoded = try JSONDecoder().decode(StructuredMeetingExtraction.self, from: data)
        guard decoded.hasCompleteSourceTraceability else {
            throw GeminiError.missingSourceTraceability
        }
        return decoded
    }

    public func summarize(text: String) async throws -> String {
        guard let token = try await keychain.loadGeminiSecret(), !token.isEmpty else {
            throw GeminiError.missingCredentials
        }
        let prompt = """
        Summarize the note below in at most 2 factual sentences without inventing details.
        Return JSON: {"summary": string}
        Note: \(text)
        """
        let rawJSON = try await generateJSON(prompt: prompt, bearerToken: token)
        struct SummaryPayload: Decodable { let summary: String }
        return try JSONDecoder().decode(SummaryPayload.self, from: Data(rawJSON.utf8)).summary
    }

    public func draftProjectUpdate(extraction: StructuredMeetingExtraction, templateHint: String?) async throws -> String {
        guard let token = try await keychain.loadGeminiSecret(), !token.isEmpty else {
            throw GeminiError.missingCredentials
        }
        let encodedFacts = String(data: try JSONEncoder().encode(extraction), encoding: .utf8) ?? "{}"
        let prompt = """
        Draft a concise 2-3 sentence project status update from these verified facts only (no invented facts).
        Return JSON: {"draft": string}
        Facts: \(encodedFacts)
        """
        let rawJSON = try await generateJSON(prompt: prompt, bearerToken: token)
        struct DraftPayload: Decodable { let draft: String }
        let decoded = try JSONDecoder().decode(DraftPayload.self, from: Data(rawJSON.utf8))
        return decoded.draft
    }

    public func critiqueDraft(draft: String, extraction: StructuredMeetingExtraction) async throws -> [String] {
        guard let token = try await keychain.loadGeminiSecret(), !token.isEmpty else {
            throw GeminiError.missingCredentials
        }
        let encodedFacts = String(data: try JSONEncoder().encode(extraction), encoding: .utf8) ?? "{}"
        let prompt = """
        Check whether the draft omits any decision, owner, due date, or risk present in the verified facts.
        Return JSON: {"issues": [string]}
        Draft: \(draft)
        Facts: \(encodedFacts)
        """
        let rawJSON = try await generateJSON(prompt: prompt, bearerToken: token)
        struct CritiquePayload: Decodable { let issues: [String] }
        return try JSONDecoder().decode(CritiquePayload.self, from: Data(rawJSON.utf8)).issues
    }

    private func generateJSON(prompt: String, bearerToken: String) async throws -> String {
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(modelName):generateContent") else {
            throw GeminiError.malformedResponse
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(bearerToken, forHTTPHeaderField: "x-goog-api-key")

        let body: [String: Any] = [
            "contents": [["parts": [["text": prompt]]]],
            "generationConfig": [
                "responseMimeType": "application/json",
                "temperature": 0.1
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GeminiError.malformedResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            connectorLogger.error("Gemini request failed with status \(http.statusCode)")
            throw GeminiError.httpFailure(http.statusCode)
        }

        struct CandidatePart: Decodable { let text: String? }
        struct CandidateContent: Decodable { let parts: [CandidatePart] }
        struct CandidateItem: Decodable { let content: CandidateContent }
        struct GenerateResponse: Decodable { let candidates: [CandidateItem]? }

        let parsed = try JSONDecoder().decode(GenerateResponse.self, from: data)
        guard let text = parsed.candidates?.first?.content.parts.first?.text else {
            throw GeminiError.malformedResponse
        }
        return text
    }
}

// MARK: - Local Markdown Notes Connector (Zero TCC Prompts)

public actor LocalMarkdownNotesConnector {
    private let validator: SafeValidator
    private let fileSystem: FileSystemPort
    private var authorizedFolders: [String]

    public init(
        authorizedFolders: [String] = [],
        validator: SafeValidator = SafeValidator(),
        fileSystem: FileSystemPort = LocalFileSystem()
    ) {
        self.authorizedFolders = authorizedFolders
        self.validator = validator
        self.fileSystem = fileSystem
    }

    public func setAuthorizedFolders(_ folders: [String]) {
        self.authorizedFolders = folders
    }

    public func listAuthorizedFolders() -> [String] {
        authorizedFolders
    }

    public func readNote(at rawPath: String) throws -> String {
        let verified = try validator.validateFilePath(rawPath, within: authorizedFolders)
        return try fileSystem.readText(at: verified)
    }

    public func searchNotes(query: String) -> [String] {
        let lowerQuery = query.lowercased()
        var matches: [String] = []
        for root in authorizedFolders {
            guard let enumerator = FileManager.default.enumerator(atPath: root) else { continue }
            while let rel = enumerator.nextObject() as? String {
                let lower = rel.lowercased()
                guard lower.hasSuffix(".md") || lower.hasSuffix(".txt") else { continue }
                let full = URL(fileURLWithPath: root).appendingPathComponent(rel).path
                if let verified = try? validator.validateFilePath(full, within: authorizedFolders),
                   let contents = try? fileSystem.readText(at: verified),
                   contents.lowercased().contains(lowerQuery) || rel.lowercased().contains(lowerQuery) {
                    matches.append(verified)
                }
            }
        }
        return matches
    }

    public func createNote(inFolder folder: String, title: String, content: String) throws -> String {
        let sanitized = title.replacingOccurrences(of: "/", with: "-")
        let target = URL(fileURLWithPath: folder).appendingPathComponent("\(sanitized).md").path
        let verified = try validator.validateNewFilePath(target, within: authorizedFolders)
        try fileSystem.writeText(content, to: verified)
        return verified
    }

    public func appendToNote(at rawPath: String, content: String) throws -> String {
        let verified = try validator.validateFilePath(rawPath, within: authorizedFolders)
        let existing = try fileSystem.readText(at: verified)
        let updated = existing.hasSuffix("\n") ? existing + content : existing + "\n" + content
        try fileSystem.writeText(updated, to: verified)
        return verified
    }
}

// MARK: - Local SQLite Projects Database Connector (M2)

public actor LocalProjectsDatabaseConnector: DatabasePort {
    public enum DatabaseError: Error, Sendable, Equatable {
        case recordNotFound(String)
        case schemaNotInspected
    }

    private let store: EncryptedStore
    private var schemaInspected = false

    public init(store: EncryptedStore) {
        self.store = store
    }

    public func seedCanonicalFixtureIfEmpty(nowISO: String) async throws {
        let existing = try await store.listProjectRecords()
        if existing.isEmpty {
            _ = try await store.saveProjectRecord(
                ProjectsRecord(
                    recordID: "proj_q3_onboarding",
                    project: "Q3 customer onboarding",
                    status: "Not started",
                    owner: nil,
                    dueDate: nil,
                    decisions: nil,
                    risks: nil,
                    actionItems: nil,
                    sourceNote: "pending",
                    lastUpdated: nowISO
                )
            )
        }
    }

    public func describeSchema() async throws -> ProjectsDatabaseSchema {
        schemaInspected = true
        return ProjectsDatabaseSchema.canonical
    }

    public func queryRecords(matchingProject name: String?) async throws -> [ProjectsRecord] {
        let all = try await store.listProjectRecords()
        guard let name, !name.isEmpty else { return all }
        return all.filter { $0.project.localizedCaseInsensitiveContains(name) }
    }

    public func readPage(recordID: String) async throws -> ProjectsRecord? {
        try await store.loadProjectRecord(id: recordID)
    }

    public func createPage(_ record: ProjectsRecord, idempotencyKey: String) async throws -> ProjectsRecord {
        guard schemaInspected else { throw DatabaseError.schemaNotInspected }
        let saved = try await store.saveProjectRecord(record)
        try await store.saveRollbackSnapshot(saved, idempotencyKey: idempotencyKey)
        return saved
    }

    public func updatePageProperties(
        recordID: String,
        record: ProjectsRecord,
        idempotencyKey: String
    ) async throws -> (updated: ProjectsRecord, rollbackSnapshot: ProjectsRecord) {
        guard schemaInspected else { throw DatabaseError.schemaNotInspected }
        guard let existing = try await store.loadProjectRecord(id: recordID) else {
            throw DatabaseError.recordNotFound(recordID)
        }
        try await store.saveRollbackSnapshot(existing, idempotencyKey: idempotencyKey)
        var next = record
        next.recordID = recordID
        let saved = try await store.saveProjectRecord(next)
        return (saved, existing)
    }

    public func appendPageContent(
        recordID: String,
        content: String,
        idempotencyKey: String
    ) async throws -> (updated: ProjectsRecord, rollbackSnapshot: ProjectsRecord) {
        guard schemaInspected else { throw DatabaseError.schemaNotInspected }
        guard let existing = try await store.loadProjectRecord(id: recordID) else {
            throw DatabaseError.recordNotFound(recordID)
        }
        try await store.saveRollbackSnapshot(existing, idempotencyKey: idempotencyKey)
        var next = existing
        var items = existing.actionItems ?? []
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            items.append(trimmed)
        }
        next.actionItems = items
        next.lastUpdated = ISO8601DateFormatter().string(from: Date())
        let saved = try await store.saveProjectRecord(next)
        return (saved, existing)
    }

    public func rollbackLatestWrite(recordID: String) async throws -> ProjectsRecord? {
        try await store.restoreLatestRollbackSnapshot(recordID: recordID)
    }
}
