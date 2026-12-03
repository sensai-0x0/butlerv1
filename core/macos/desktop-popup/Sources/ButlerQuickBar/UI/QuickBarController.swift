import AppKit
import SwiftUI

/// A borderless, non-activating panel: it takes typing without bringing Butler forward, so the
/// app you were in stays active and gets focus back when the bar closes.
final class QuickBarPanel: NSPanel {
    var onEscape: (() -> Void)?
    var onResign: (() -> Void)?

    init(size: CGSize) {
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        isFloatingPanel = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        isMovableByWindowBackground = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        setAccessibilitySubrole(.floatingWindow)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func resignKey() {
        super.resignKey()
        onResign?()
    }
}

/// Owns the bar's panel and model. The host passes in context and carries out intents.
@MainActor
public final class QuickBarController {
    /// Fraction of the visible screen height above the bar's top edge.
    public static let topFraction: CGFloat = 0.22

    public let model: QuickBarModel
    private let theme: QuickBarTheme
    private let panel: QuickBarPanel

    public var isVisible: Bool { panel.isVisible }

    public init(theme: QuickBarTheme, openAppShortcut: String, perform: @escaping (QuickBarIntent) -> Void) {
        let closer = Closer()
        self.theme = theme
        self.model = QuickBarModel(perform: perform, close: { closer.action?() })
        self.panel = QuickBarPanel(size: theme.windowSize)
        let hosting = NSHostingView(rootView: QuickBarView(model: model, theme: theme, openAppShortcut: openAppShortcut))
        hosting.frame = NSRect(origin: .zero, size: theme.windowSize)
        panel.contentView = hosting
        panel.onEscape = { [weak self] in self?.model.cancel() }
        panel.onResign = { [weak self] in self?.hide() }
        closer.action = { [weak self] in self?.hide() }
    }

    public func toggle(context: @autoclosure () -> QuickBarContext) {
        isVisible ? hide() : show(context: context())
    }

    public func show(context: QuickBarContext) {
        model.present(context)
        panel.setFrame(frame(), display: true)
        panel.makeKeyAndOrderFront(nil)
        NSAccessibility.post(element: panel, notification: .created)
    }

    /// Live refresh while open (for example, a suggestion expired).
    public func update(context: QuickBarContext) {
        guard isVisible else { return }
        model.update(context)
    }

    public func hide() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
    }

    /// Centred on the screen under the pointer, in the upper part of the screen like Spotlight.
    private func frame() -> NSRect {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(origin: .zero, size: theme.windowSize)
        let size = theme.windowSize
        let top = visible.maxY - visible.height * Self.topFraction + theme.metrics.shadowMargin
        return NSRect(x: visible.midX - size.width / 2, y: top - size.height, width: size.width, height: size.height)
    }
}

/// Lets the model's close callback reach the controller that owns it without a retain cycle.
@MainActor
private final class Closer {
    var action: (() -> Void)?
}
