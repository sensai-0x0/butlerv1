import AppKit
import ButlerCore
import CryptoKit
import Foundation

@MainActor
private func bootstrapButlerMacHost() -> Never {
    let app = NSApplication.shared
    let keychain = KeychainService()
    let controller = Controller(clock: SystemClock())

    let key: SymmetricKey
    if let loaded = try? SecBootstrapHelper.blockingKey(from: keychain) {
        key = loaded
    } else {
        key = SymmetricKey(size: .bits256)
    }

    guard let store = try? EncryptedStore(encryptionKey: key) else {
        fatalError("Failed to initialize Butler EncryptedStore")
    }

    let notesConnector = LocalMarkdownNotesConnector()
    let projectsDB = LocalProjectsDatabaseConnector(store: store)
    let bridgeServer = BridgeServerActor(controller: controller, consentStore: keychain)
    let viewModel = ButlerConsoleViewModel(
        controller: controller,
        store: store,
        keychain: keychain,
        notesConnector: notesConnector,
        projectsDB: projectsDB
    )

    let delegate = ButlerAppDelegate(viewModel: viewModel, bridgeServer: bridgeServer)
    app.delegate = delegate
    app.run()
    exit(0)
}

private enum SecBootstrapHelper {
    static func blockingKey(from keychain: KeychainService) throws -> SymmetricKey {
        let semaphore = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: Result<SymmetricKey, Error>?
        Task.detached {
            do {
                let key = try await keychain.getOrCreateStorageKey()
                result = .success(key)
            } catch {
                result = .failure(error)
            }
            semaphore.signal()
        }
        semaphore.wait()
        return try result!.get()
    }
}

bootstrapButlerMacHost()
