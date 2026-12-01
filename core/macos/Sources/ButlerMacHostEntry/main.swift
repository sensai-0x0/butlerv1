import ButlerMacHostKit

@MainActor
private func entryPoint() -> Never {
    ButlerMacHostLauncher.run()
}

entryPoint()
