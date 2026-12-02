import ButlerCore
@testable import ButlerMacHostKit
import Foundation
import Testing

@Suite("Goal document export (goals.export_document)")
struct GoalExporterTests {
    private func folder() throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("butler-export-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.path
    }

    @Test("writes a new file once, treats an identical re-export as done, and never overwrites")
    func noOverwrite() async throws {
        let root = try folder()
        let exporter = GoalDocumentExporter(authorizedFolders: { [root] })
        let name = GoalDocumentExporter.fileName(goalTitle: "My consultancy", documentName: "Business plan")
        let first = try await exporter.export(markdown: "# Plan", goalID: "g", documentID: "business_plan",
                                              version: 2, fileName: name, folder: root).get()
        #expect(!first.alreadyExported)
        #expect(first.idempotencyKey == "g:business_plan@2:goals.export_document")
        #expect(try String(contentsOfFile: first.path, encoding: .utf8) == "# Plan")
        let again = try await exporter.export(markdown: "# Plan", goalID: "g", documentID: "business_plan",
                                              version: 2, fileName: name, folder: root).get()
        #expect(again.alreadyExported)
        let clash = await exporter.export(markdown: "# Different", goalID: "g", documentID: "business_plan",
                                          version: 3, fileName: name, folder: root)
        #expect(clash == .failure(.fileExists))
        #expect(try String(contentsOfFile: first.path, encoding: .utf8) == "# Plan")
    }

    @Test("refuses folders the user has not authorized and empty documents")
    func refusals() async throws {
        let root = try folder()
        let elsewhere = try folder()
        let exporter = GoalDocumentExporter(authorizedFolders: { [root] })
        #expect(await exporter.export(markdown: "# x", goalID: "g", documentID: "d", version: 1,
                                      fileName: "x.md", folder: elsewhere) == .failure(.notAuthorized))
        #expect(await exporter.export(markdown: "# x", goalID: "g", documentID: "d", version: 1,
                                      fileName: "../x.md", folder: root) == .failure(.notAuthorized))
        #expect(await exporter.export(markdown: nil, goalID: "g", documentID: "d", version: 1,
                                      fileName: "x.md", folder: root) == .failure(.nothingToExport))
    }

    @Test("file names cannot escape the folder")
    func fileNames() {
        #expect(GoalDocumentExporter.fileName(goalTitle: "a/b", documentName: "c:d") == "a-b - c-d.md")
        // Leading and trailing dots and spaces are trimmed, so no name is "." or ".." or hidden.
        #expect(GoalDocumentExporter.fileName(goalTitle: "..", documentName: ".") == "-.md")
        #expect(GoalDocumentExporter.fileName(goalTitle: " ", documentName: ".") == "-.md")
    }
}
