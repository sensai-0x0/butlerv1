import ButlerMacHostKit

@main
enum ButlerXcodeAppEntry {
    @MainActor
    static func main() {
        ButlerMacHostLauncher.run()
    }
}
