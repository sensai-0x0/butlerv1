import AppKit
import ButlerCore
import Foundation
import KeyboardShortcuts
import os
import SwiftUI

private let appLogger = Logger(subsystem: "com.metacogna.butler", category: "app")

extension KeyboardShortcuts.Name {
    static let openCaptureBar = Self("openCaptureBar", default: .init(.b, modifiers: [.command, .shift]))
}

/// Non-focus-stealing NSPanel that restores focus to the prior application on `Escape`.
public final class NonStealingCapturePanel: NSPanel {
    public var onEscapePressed: (() -> Void)?

    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.title = "Butler · Workflow Mirror"
        self.isFloatingPanel = true
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.hidesOnDeactivate = false
    }

    public override var canBecomeKey: Bool { true }

    public override func cancelOperation(_ sender: Any?) {
        onEscapePressed?()
    }
}

@MainActor
public final class ButlerAppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var panel: NonStealingCapturePanel?
    private var previousApp: NSRunningApplication?

    private let viewModel: ButlerConsoleViewModel
    private let bridgeServer: BridgeServerActor

    public init(viewModel: ButlerConsoleViewModel, bridgeServer: BridgeServerActor) {
        self.viewModel = viewModel
        self.bridgeServer = bridgeServer
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Single-instance check
        if let bundleID = Bundle.main.bundleIdentifier {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            if running.count > 1 {
                appLogger.info("Another Butler instance is already active; exiting cleanly.")
                NSApp.terminate(nil)
                return
            }
        }

        // Silent LSUIElement menu-bar setup (zero Dock icon, zero startup TCC prompts)
        NSApp.setActivationPolicy(.accessory)
        setupStatusItem()
        setupPanel()

        KeyboardShortcuts.onKeyUp(for: .openCaptureBar) { [weak self] in
            Task { @MainActor in
                self?.toggleConsole()
            }
        }

        Task {
            try? await bridgeServer.start()
            await viewModel.bootstrap()
            refreshStatusBadge()
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        Task {
            await bridgeServer.stop()
        }
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked)
        item.button?.title = "Butler"
        item.button?.setAccessibilityLabel("Butler workflow companion")
        self.statusItem = item
    }

    private func setupPanel() {
        let rect = NSRect(x: 0, y: 0, width: 920, height: 640)
        let panel = NonStealingCapturePanel(contentRect: rect)
        panel.center()
        panel.contentView = NSHostingView(rootView: ButlerConsoleView(viewModel: viewModel))
        panel.onEscapePressed = { [weak self] in
            self?.closeWithEscape()
        }
        self.panel = panel
    }

    @objc private func statusItemClicked() {
        toggleConsole()
    }

    public func toggleConsole() {
        guard let panel else { return }
        if panel.isVisible {
            closeWithEscape()
        } else {
            previousApp = NSWorkspace.shared.frontmostApplication
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    /// Closes console on Escape while preserving active candidate and restoring previous app focus.
    private func closeWithEscape() {
        panel?.orderOut(nil)
        Task {
            _ = await viewModel.controller.handlePreviewChoice(.cancel)
            await MainActor.run {
                self.previousApp?.activate(options: [])
                self.refreshStatusBadge()
            }
        }
    }

    private func refreshStatusBadge() {
        Task {
            let state = await viewModel.controller.state
            await MainActor.run {
                if state == .available {
                    self.statusItem?.button?.title = "Butler · 1"
                    self.statusItem?.button?.setAccessibilityLabel("Butler, 1 suggestion for the active context")
                } else {
                    self.statusItem?.button?.title = "Butler"
                    self.statusItem?.button?.setAccessibilityLabel("Butler workflow companion")
                }
            }
        }
    }
}
