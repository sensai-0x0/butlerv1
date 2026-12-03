import AppKit
import ButlerCore
import ButlerIntelligenceHost
import Combine
import SwiftUI

/// A transparent, non-activating window that holds the glass. It becomes key for typing without
/// activating Butler, so the app you were in stays frontmost and its focused field is untouched.
final class GlassWindow: NSPanel {
    var onEscape: (() -> Void)?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

/// The glass's position inside the window and whether it is showing. SwiftUI animates both.
@MainActor
final class GlassFrame: ObservableObject {
    @Published var rect: CGRect = .zero
    @Published var shown = false
}

/// Shows the glass under the menu-bar mark, grows it with the work, and fills the screen in Focus.
@MainActor
public final class ButlerPanelController {
    public let model: ButlerPanelModel
    let services: GlassServices
    let state = GlassPanelState()
    private let frame = GlassFrame()
    private let window = GlassWindow()
    private var screenRect: CGRect = .zero
    private var layoutToken = 0
    private var observers: Set<AnyCancellable> = []

    /// The menu-bar mark's frame on screen, so the glass can drop from it.
    var anchor: () -> CGRect? = { nil }
    var onShow: () -> Void = {}
    var onHide: () -> Void = {}

    public var isVisible: Bool { window.isVisible }

    public init(model: ButlerPanelModel, settings: PanelSettingsModel, console: ButlerConsoleViewModel,
                library: RoutineLibrary, runner: RoutineRunner, conversation: ConversationViewModel,
                runtime: IntelligenceRuntimeController, goals: SuggestedGoalCenter, lessons: LessonCenter,
                supervisor: SupervisorController) {
        self.model = model
        services = GlassServices(
            state: state, console: console, panel: model, settings: settings, tracker: FrontmostAppTracker(),
            library: library, runner: runner, conversation: conversation, runtime: runtime,
            goalCenter: goals, lessons: lessons, supervisor: supervisor
        )
        services.onClose = { [weak self] in self?.hide() }
        state.onLayoutChange = { [weak self] in self?.relayout() }
        window.onEscape = { [weak self] in self?.escape() }
        window.contentView = NSHostingView(rootView: GlassChrome(services: services, frame: frame))
        runner.$phase.map { $0 != .idle }.removeDuplicates().dropFirst()
            .sink { [weak self] _ in Task { @MainActor in self?.relayout() } }
            .store(in: &observers)
        NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification, object: window)
            .sink { [weak self] _ in Task { @MainActor in self?.closeIfIdle() } }
            .store(in: &observers)
    }

    public func toggle() {
        isVisible ? hide() : show()
    }

    /// Opens the panel, optionally on a given view. Studio views open in Focus.
    func show(_ route: GlassRoute? = nil, focus: Bool = false) {
        if let route { state.jump(to: route) }
        if focus, !state.focus { state.toggleFocus() }
        guard !isVisible else {
            window.makeKey()
            return
        }
        screenRect = targetRect()
        let windowFrame = GlassGeometry.windowFrame(covering: [screenRect])
        window.setFrame(windowFrame, display: false)
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) {
            frame.rect = GlassGeometry.local(screenRect, in: windowFrame)
            frame.shown = false
        }
        window.makeKeyAndOrderFront(nil)
        onShow()
        withAnimation(Glass.pop(ButlerStyle.reduceMotion)) { frame.shown = true }
    }

    /// Opens the routine's run view from a suggestion.
    public func showRoutine(_ routine: Routine) {
        services.runner.start(routine)
        show(.routines)
    }

    func showAsk(chat: Bool) {
        state.setAskMode(chat ? .chat : .selection)
        show(.ask)
    }

    public func hide() {
        guard isVisible else { return }
        withAnimation(.easeOut(duration: 0.14)) { frame.shown = false }
        let token = layoutToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
            guard let self, self.layoutToken == token, !self.frame.shown else { return }
            self.window.orderOut(nil)
            if self.state.focus { self.state.toggleFocus() }
            self.state.reset()
            self.model.reset()
            self.onHide()
        }
    }

    /// Escape steps out of a sheet, then the Why column, then closes.
    private func escape() {
        if state.sheet != nil { return state.dismissSheet() }
        if state.inspector { return state.setInspector(false) }
        hide()
    }

    /// Like a menu: clicking elsewhere closes the glass, except in Focus or while a decision is open.
    private func closeIfIdle() {
        guard isVisible, !state.focus, state.sheet == nil else { return }
        if case .running = services.runner.phase { return }
        hide()
    }

    private func targetRect() -> CGRect {
        let screen = screenForAnchor()
        let visible = screen.visibleFrame
        let size = state.desiredSize(screen: visible.size, running: services.runner.phase != .idle)
        let anchorMaxX = anchor()?.maxX ?? visible.maxX - GlassSizing.margin
        return GlassGeometry.glassRect(size: size, anchorMaxX: anchorMaxX, visible: visible, focus: state.focus)
    }

    private func screenForAnchor() -> NSScreen {
        if let anchor = anchor(), let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchor) }) {
            return screen
        }
        return NSScreen.main ?? NSScreen.screens[0]
    }

    /// Grow the window to cover both shapes, spring the glass, then shrink the window to fit.
    private func relayout() {
        guard isVisible else { return }
        let next = targetRect()
        guard next != screenRect else { return }
        let previous = screenRect
        screenRect = next
        layoutToken += 1
        let token = layoutToken
        let covering = GlassGeometry.windowFrame(covering: [previous, next])
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) { frame.rect = GlassGeometry.local(previous, in: covering) }
        window.setFrame(covering, display: true)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.layoutToken == token else { return }
            withAnimation(Glass.move(ButlerStyle.reduceMotion)) {
                self.frame.rect = GlassGeometry.local(next, in: covering)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, self.layoutToken == token else { return }
            let fitted = GlassGeometry.windowFrame(covering: [next])
            withTransaction(instant) { self.frame.rect = GlassGeometry.local(next, in: fitted) }
            self.window.setFrame(fitted, display: true)
        }
    }
}

/// The window's content: the glass at its animated rect, with its shadow, popping in from the
/// menu-bar corner when it opens.
struct GlassChrome: View {
    let services: GlassServices
    @ObservedObject var frame: GlassFrame
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            GlassPanelView(services: services)
                .frame(width: frame.rect.width, height: frame.rect.height)
                .shadow(color: .black.opacity(0.28), radius: 30, y: 18)
                .scaleEffect(frame.shown || reduceMotion ? 1 : 0.94, anchor: .topTrailing)
                .opacity(frame.shown ? 1 : 0)
                .offset(x: frame.rect.minX, y: frame.rect.minY)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
