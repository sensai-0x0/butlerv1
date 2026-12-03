import AppKit
import ButlerCore
import CryptoKit
import Foundation
import os

private let launcherLogger = Logger(subsystem: "com.metacogna.butler", category: "launcher")

@MainActor
public enum ButlerMacHostLauncher {
    // Retain delegate for lifetime of NSApplication (NSApp.delegate is weak).
    private static var retainedDelegate: ButlerAppDelegate?

    public static func run() -> Never {
        let app = NSApplication.shared
        let environment = AppEnvironment.resolve()
        let keychain = KeychainService(service: environment.keychainService)
        let providerCredentials = makeProviderCredentialStore(environment: environment, keychain: keychain)
        let controller = Controller(clock: SystemClock())
        launcherLogger.info("Butler environment: \(environment.rawValue, privacy: .public)")

        let key: SymmetricKey
        do {
            key = try SecBootstrapHelper.blockingKey(from: keychain)
        } catch {
            launcherLogger.error("Keychain storage key unavailable; falling back to ephemeral session key.")
            key = SymmetricKey(size: .bits256)
        }

        guard let store = try? EncryptedStore(directoryURL: environment.applicationSupportDirectory, encryptionKey: key) else {
            fatalError("Failed to initialize Butler EncryptedStore")
        }

        let notesConnector = LocalMarkdownNotesConnector()
        let projectsDB = LocalProjectsDatabaseConnector(store: store)
        let actionRunner = ActionRunner(authorizedRootsProvider: {
            await notesConnector.listAuthorizedFolders()
        })
        let bridgeServer = BridgeServerActor(
            controller: controller,
            consentStore: keychain,
            actionRunner: actionRunner,
            draftSink: store
        )
        let viewModel = ButlerConsoleViewModel(
            controller: controller,
            store: store,
            keychain: keychain,
            environment: environment,
            providerCredentials: providerCredentials,
            notesConnector: notesConnector,
            projectsDB: projectsDB,
            bridgeServer: bridgeServer
        )

        let delegate = ButlerAppDelegate(viewModel: viewModel, bridgeServer: bridgeServer)
        retainedDelegate = delegate
        app.delegate = delegate
        app.run()
        exit(0)
    }

    private static func makeProviderCredentialStore(
        environment: AppEnvironment, keychain: KeychainService
    ) -> any ProviderCredentialStore {
        #if DEBUG
        if environment.usesDotenvCredentials {
            do {
                let store = try DotenvCredentialStore.loadDevelopment(config: environment.config)
                launcherLogger.info("Development provider credentials: dotenv")
                return store
            } catch {
                launcherLogger.error("Development dotenv could not be read; no provider keys loaded.")
                return DotenvCredentialStore(values: [:], config: environment.config)
            }
        }
        #endif
        return keychain
    }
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
