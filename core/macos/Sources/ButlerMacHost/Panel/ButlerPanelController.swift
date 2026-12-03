import AppKit
import ButlerCore
import SwiftUI

/// Larger Butler surface for the palette, context, results, history and settings (task-uiux 3.4).
/// Non-activating: it becomes key for typing without activating Butler, so the host app stays
/// frontmost and its focused field is untouched when the panel closes.
final class ButlerPanel: NSPanel {
    var onEscape: (() -> Void)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: DesignTokens.Size.panelWidth, height: 200),
            styleMask: [.nonactivatingPanel, .titled, .resizable, .fullSizeContentView, .closable],
            backing: .buffered,
            defer: true
        )
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        standardWindowButton(.closeButton)?.isHidden = true
        isMovableByWindowBackground = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = false
        minSize = NSSize(width: DesignTokens.Size.panelWidth, height: 160)
        maxSize = NSSize(width: DesignTokens.Size.panelMaxWidth, height: 1200)
    }

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

@MainActor
public final class ButlerPanelController {
    public let model: ButlerPanelModel
    let library: RoutineLibrary
    let runner: RoutineRunner
    let conversation: ConversationViewModel
    let runtime: IntelligenceRuntimeController
    let goals: SuggestedGoalCenter
    let lessons: LessonCenter
    let tracker = FrontmostAppTracker()
    private let panel = ButlerPanel()
    private let settings: PanelSettingsModel
    private var placement = PanelPlacement.stored()

    public var isVisible: Bool { panel.isVisible }

    public init(model: ButlerPanelModel, settings: PanelSettingsModel, library: RoutineLibrary, runner: RoutineRunner,
                conversation: ConversationViewModel, runtime: IntelligenceRuntimeController, goals: SuggestedGoalCenter,
                lessons: LessonCenter) {
        self.lessons = lessons
        self.model = model
        self.settings = settings
        self.library = library
        self.runner = runner
        self.conversation = conversation
        self.runtime = runtime
        self.goals = goals
        panel.onEscape = { [weak self] in self?.hide() }
    }

    public func toggle() {
        isVisible ? hide() : show()
    }

    /// Opens the panel. `full` forces all three regions even in palette placement
    /// (used by "What Butler can see now…" and Settings…).
    /// Opens the Routines tab and starts the routine (from a suggestion chip).
    public func showRoutine(_ routine: Routine) {
        runner.start(routine)
        show(full: true, tab: .routines)
    }

    public func show(full: Bool = false, settingsTab: Bool = false) {
        show(full: full, tab: settingsTab ? .settings : .butler)
    }

    func show(full: Bool, tab: ButlerPanelView.Tab) {
        placement = PanelPlacement.stored()
        if full, placement == .palette { placement = .dockedRight }
        let root = ButlerPanelView(
            model: model,
            assist: model.assist,
            settings: settings,
            tracker: tracker,
            compact: placement == .palette,
            initialTab: tab,
            library: library,
            runner: runner,
            conversation: conversation,
            runtime: runtime,
            goals: goals,
            lessons: lessons,
            onPlacement: { [weak self] in self?.setPlacement($0) },
            onClose: { [weak self] in self?.hide() }
        )
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = [.preferredContentSize]
        panel.contentView = hosting
        let size = hosting.fittingSize
        panel.setFrame(frame(for: CGSize(width: max(size.width, DesignTokens.Size.panelWidth), height: size.height)), display: true)
        panel.makeKeyAndOrderFront(nil)
        animateIn()
    }

    public func hide() {
        panel.orderOut(nil)
        model.reset()
    }

    private func setPlacement(_ next: PanelPlacement) {
        PanelPlacement.store(next)
        show(settingsTab: true)
    }

    /// 200 ms slide and fade (task-uiux 7.1); instant with Reduce Motion.
    private func animateIn() {
        guard !ButlerStyle.reduceMotion else { return }
        let target = panel.frame
        panel.alphaValue = 0
        panel.setFrame(target.offsetBy(dx: placement == .dockedRight ? 12 : 0, dy: placement == .dockedRight ? 0 : -8), display: false)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = DesignTokens.Motion.panel
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(target, display: true)
        }
    }

    private func frame(for size: CGSize) -> NSRect {
        let visible = NSScreen.main?.visibleFrame ?? .zero
        switch placement {
        case .palette:
            return NSRect(x: visible.midX - size.width / 2, y: visible.maxY - visible.height * 0.25 - size.height,
                          width: size.width, height: size.height)
        case .dockedRight:
            return NSRect(x: visible.maxX - size.width - 12, y: visible.maxY - visible.height + 12,
                          width: size.width, height: visible.height - 24)
        case .besideWindow:
            guard let window = activeWindowFrame() else {
                placement = .dockedRight
                return frame(for: size)
            }
            let roomRight = visible.maxX - window.maxX
            let x = roomRight >= size.width + 12 ? window.maxX + 12 : max(visible.minX + 12, window.minX - size.width - 12)
            return NSRect(x: x, y: min(window.maxY, visible.maxY) - size.height, width: size.width, height: size.height)
        }
    }

    /// The focused window of the frontmost enabled app, via Accessibility when it is allowed.
    private func activeWindowFrame() -> CGRect? {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication,
              model.assist.policy.isEnabled(bundleID: app.bundleIdentifier),
              let rect = AXElement.application(pid: app.processIdentifier)
                .element(kAXFocusedWindowAttribute)?.frame() else { return nil }
        return ChipPlacement.fromAccessibility(rect, primaryHeight: NSScreen.screens.first?.frame.height ?? 0)
    }
}
