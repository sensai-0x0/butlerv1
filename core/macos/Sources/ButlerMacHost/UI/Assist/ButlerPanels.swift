import AppKit
import SwiftUI

/// Base for every Butler overlay: borderless, non-activating, visible on all Spaces and
/// over full-screen apps, transparent so SwiftUI draws the surface (task-uiux 3.2–3.5).
class ButlerOverlayPanel: NSPanel {
    var onEscape: (() -> Void)?
    private let keyable: Bool

    init(keyable: Bool, level: NSWindow.Level) {
        self.keyable = keyable
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: true
        )
        self.level = level
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        self.isFloatingPanel = true
        self.hidesOnDeactivate = false
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.isReleasedWhenClosed = false
        self.becomesKeyOnlyIfNeeded = true
        self.animationBehavior = .none
    }

    override var canBecomeKey: Bool { keyable }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    /// Hosts `view` and sizes the panel to its ideal size.
    func host<V: View>(_ view: V) -> CGSize {
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = [.intrinsicContentSize]
        contentView = hosting
        let size = hosting.fittingSize
        setContentSize(size)
        return size
    }
}

/// Chip layer: never takes keyboard focus, so typing in the host app is never interrupted.
final class ContextChipPanel: ButlerOverlayPanel {
    init() { super.init(keyable: false, level: .statusBar) }
}

/// Card layer: takes focus only when the user explicitly opens it. As a non-activating
/// panel it becomes key without activating Butler, so the host app stays frontmost.
final class ContextCardPanel: ButlerOverlayPanel {
    init() { super.init(keyable: true, level: .statusBar) }
}

/// Confirmation layer: takes focus and blocks accidental action until Confirm or Cancel.
final class ConfirmationPanel: ButlerOverlayPanel {
    init() { super.init(keyable: true, level: .modalPanel) }
}

/// Brief translucent highlight over a changed range in the host app (task-uiux 7.1).
final class FlashPanel: ButlerOverlayPanel {
    init() {
        super.init(keyable: false, level: .statusBar)
        ignoresMouseEvents = true
        hasShadow = false
    }
}
