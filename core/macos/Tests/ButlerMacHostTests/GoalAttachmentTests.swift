import ButlerCore
@testable import ButlerMacHostKit
import Foundation
import Testing

@Suite("Goal answer attachments (guided-goals G2.3.3)")
struct GoalAttachmentTests {
    private func file(_ name: String, _ contents: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("butler-attach-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @Test("reads only the picked text file, within limits")
    func reads() throws {
        let reader = GoalAttachmentReader()
        #expect(reader.read(try file("notes.md", "  Competitor A charges more.\n")) == .success("Competitor A charges more."))
        #expect(reader.read(try file("data.csv", "a,b")) == .failure(.unsupportedType))
        #expect(reader.read(try file("empty.txt", "   ")) == .failure(.empty))
        let long = String(repeating: "word ", count: GoalDiscovery.maxLongTextLength)
        #expect(reader.read(try file("long.txt", long)) == .failure(.tooLarge))
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("nope-\(UUID().uuidString).md")
        #expect(reader.read(missing) == .failure(.notReadable))
    }

    @Test("a symlink is resolved and must lead to a regular file")
    func symlink() throws {
        let target = try file("real.md", "Real notes")
        let link = target.deletingLastPathComponent().appendingPathComponent("link.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        #expect(GoalAttachmentReader().read(link) == .success("Real notes"))
        let dirLink = target.deletingLastPathComponent().appendingPathComponent("dir.md")
        try FileManager.default.createSymbolicLink(at: dirLink, withDestinationURL: FileManager.default.temporaryDirectory)
        #expect(GoalAttachmentReader().read(dirLink) == .failure(.notReadable))
    }

    @Test("an attached answer is recorded as from the user's file")
    @MainActor
    func viewModel() async throws {
        let coordinator = GoalCoordinator(repository: InMemoryGoalRepository(),
                                          registry: BlueprintRegistry(source: BundleBlueprintSource()),
                                          router: CapabilityRouter(adapters: []), now: { 1 })
        let vm = GoalsViewModel(coordinator: coordinator, exporter: GoalDocumentExporter(authorizedFolders: { [] }),
                                defaults: UserDefaults(suiteName: "butler.attach.\(UUID().uuidString)")!)
        await vm.start(blueprintID: "establish-business", title: "Shop")
        await vm.attachFile(questionID: "market_sources", url: try file("market.md", "Three cafés nearby."))
        #expect(vm.workspace?.goal.answers["market_sources"]?.provenance == .userUpload)
        #expect(vm.workspace?.goal.answers["market_sources"]?.text == "Three cafés nearby.")
        await vm.attachFile(questionID: "market_sources", url: try file("x.pdf", "%PDF"))
        #expect(vm.errorMessage == "Choose a plain text or Markdown file.")
    }
}
