import AppKit
import ButlerCore
import Foundation
import os
import SwiftUI

private let appLogger = Logger(subsystem: "com.metacogna.butler", category: "app")

/// Non-focus-stealing NSPanel that restores focus to the prior application on `Escape`.
public final class NonStealingCapturePanel: NSPanel {
    public var onEscapePressed: (() -> Void)?

    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        // Raycast-style: no title bar chrome, rounded window, drag anywhere to move.
        self.title = "Butler"
        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.isMovableByWindowBackground = true
        [.closeButton, .miniaturizeButton, .zoomButton].forEach { standardWindowButton($0)?.isHidden = true }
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
    private var hotkeyManager: CarbonHotkeyManager?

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
        setupMainMenu()
        setupStatusItem()
        setupPanel()

        hotkeyManager = CarbonHotkeyManager { [weak self] in
            self?.toggleConsole()
        }

        Task {
            await bridgeServer.setUIEventHandler { [weak self] event in
                await self?.handleBridgeEvent(event)
            }
            do {
                try await bridgeServer.start()
            } catch {
                appLogger.error("Failed to start butler-bridge AF_UNIX listener.")
            }
            await viewModel.bootstrap()
            refreshStatusBadge()
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        Task {
            await bridgeServer.stop()
        }
    }

    /// Minimal Application + Edit menu so Cmd+C / Cmd+V / Cmd+A / Cmd+Z / Cmd+Q
    /// work reliably inside SwiftUI TextEditor/TextField in an LSUIElement app.
    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Quit Butler", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        if let icon = BrandAssets.menuBarIcon() {
            item.button?.image = icon
            item.button?.imagePosition = .imageLeading
        }
        self.statusItem = item
        applyStatusBadge(.idle)
    }

    private enum StatusBadge {
        case idle, suggestion, paused
    }

    /// With the logo available the chip is the mark plus a short cue ("1", "Paused");
    /// without it (e.g. `swift run`) it falls back to the full text label.
    private func applyStatusBadge(_ badge: StatusBadge) {
        guard let button = statusItem?.button else { return }
        let hasIcon = button.image != nil
        switch badge {
        case .idle:
            button.title = hasIcon ? "" : "Butler"
            button.appearsDisabled = false
            button.setAccessibilityLabel("Butler workflow companion")
        case .suggestion:
            button.title = hasIcon ? " 1" : "Butler · 1"
            button.appearsDisabled = false
            button.setAccessibilityLabel("Butler, 1 suggestion for the active context")
        case .paused:
            button.title = hasIcon ? "" : "Butler (Paused)"
            button.appearsDisabled = hasIcon
            button.setAccessibilityLabel("Butler paused")
        }
        button.toolTip = button.accessibilityLabel()
    }

    private func setupPanel() {
        let rect = NSRect(x: 0, y: 0, width: ButlerTheme.Panel.macWidth, height: ButlerTheme.Panel.macHeight)
        let panel = NonStealingCapturePanel(contentRect: rect)
        panel.contentView = NSHostingView(rootView: ButlerPanelView(viewModel: viewModel))
        positionPanel(panel)
        panel.onEscapePressed = { [weak self] in
            guard let self else { return }
            // Escape peels back actions and sub-screens first; at Home it closes the panel.
            if !self.viewModel.handleEscape() {
                self.closeWithEscape()
            }
        }
        self.panel = panel
    }

    /// Upper third of the active screen, like a command palette.
    private func positionPanel(_ panel: NSPanel) {
        guard let screen = NSScreen.main?.visibleFrame else {
            panel.center()
            return
        }
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: screen.midX - size.width / 2, y: screen.maxY - size.height - screen.height * 0.18))
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showStatusMenu()
            return
        }
        toggleConsole()
    }

    private func showStatusMenu() {
        guard let button = statusItem?.button else { return }
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Open Butler (⌘⇧B)", action: #selector(openConsoleFromMenu), keyEquivalent: ""))

        if let candidate = viewModel.activeCandidate {
            let cue = NSMenuItem(title: "Review suggestion: \(candidate.targetSummary)", action: #selector(openConsoleFromMenu), keyEquivalent: "")
            menu.addItem(cue)
        }

        menu.addItem(NSMenuItem.separator())
        let pauseTitle = viewModel.butlerEnabled ? "Pause Butler" : "Resume Butler"
        menu.addItem(NSMenuItem(title: pauseTitle, action: #selector(toggleButlerEnabledFromMenu), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit Butler", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        statusItem?.menu = menu
        button.performClick(nil)
        statusItem?.menu = nil
    }

    @objc private func openConsoleFromMenu() {
        if panel?.isVisible != true {
            toggleConsole()
        }
    }

    @objc private func toggleButlerEnabledFromMenu() {
        Task {
            await viewModel.setButlerEnabled(!viewModel.butlerEnabled)
            refreshStatusBadge()
        }
    }

    public func toggleConsole() {
        guard let panel else { return }
        if panel.isVisible {
            closeWithEscape()
        } else {
            previousApp = NSWorkspace.shared.frontmostApplication
            positionPanel(panel)
            Task {
                _ = await viewModel.controller.openPreview()
                await viewModel.refreshBridgeStatus()
            }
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

    private func handleBridgeEvent(_ event: BridgeUIEvent) async {
        switch event {
        case let .contextCaptured(noteText, sourceRef, _, candidate):
            await viewModel.ingestChromeContext(noteText: noteText, sourceRef: sourceRef, candidate: candidate)
            refreshStatusBadge()
        case .candidateCleared:
            await viewModel.clearActiveCandidate()
            refreshStatusBadge()
        case let .consentChanged(enabled, learning):
            await viewModel.syncConsentFromBridge(enabled: enabled, learningEnabled: learning)
            refreshStatusBadge()
        case .actionExecuted:
            refreshStatusBadge()
        case let .chromeActivity(activity):
            viewModel.applyChromeActivity(activity)
        case let .workflowSavedFromChrome(workflow):
            await viewModel.workflowArrivedFromChrome(workflow)
        case .clientsChanged:
            await viewModel.refreshBridgeStatus()
        }
    }

    private func refreshStatusBadge() {
        Task {
            let state = await viewModel.controller.state
            let enabled = await viewModel.controller.enabled
            await MainActor.run {
                if !enabled {
                    self.applyStatusBadge(.paused)
                } else if state == .available || state == .previewing {
                    self.applyStatusBadge(.suggestion)
                } else {
                    self.applyStatusBadge(.idle)
                }
            }
        }
    }
}
