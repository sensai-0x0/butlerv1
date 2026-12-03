import Combine
import CoreGraphics
import Foundation

/// A decision that rises from the bottom as a sheet: what happens, and a named way out.
struct GlassSheet: Identifiable {
    enum Tone { case primary, danger }

    let id = UUID()
    let title: String
    let message: String
    let confirmTitle: String
    var cancelTitle = "Cancel"
    let tone: Tone
    let action: () -> Void

    init(title: String, message: String, confirmTitle: String, cancelTitle: String = "Cancel",
         tone: Tone, action: @escaping () -> Void) {
        self.title = title
        self.message = message
        self.confirmTitle = confirmTitle
        self.cancelTitle = cancelTitle
        self.tone = tone
        self.action = action
    }
}

/// A short confirmation of what just happened, with Undo when it can be taken back.
struct GlassToast: Identifiable, Equatable {
    let id: UUID
    let text: String
    let canUndo: Bool

    static func == (lhs: GlassToast, rhs: GlassToast) -> Bool { lhs.id == rhs.id }
}

/// Where the glass panel is and what floats over it. Views read it; only these methods change it,
/// and every change that alters the panel's size calls `onLayoutChange` so the window can follow.
@MainActor
final class GlassPanelState: ObservableObject {
    @Published private(set) var navigation = GlassNavigation()
    @Published private(set) var inspector = false
    @Published private(set) var focus = false
    @Published private(set) var sheet: GlassSheet?
    @Published private(set) var toast: GlassToast?
    @Published private(set) var askMode: AskMode = .selection

    enum AskMode: CaseIterable {
        case selection, chat
        var title: String { self == .selection ? "Selection" : "Chat" }
    }

    func setAskMode(_ mode: AskMode) { askMode = mode }

    var onLayoutChange: () -> Void = {}
    private var undo: (() -> Void)?
    private var toastTask: Task<Void, Never>?
    private let toastSeconds: Double

    init(toastSeconds: Double = 4.2) {
        self.toastSeconds = toastSeconds
    }

    /// Now's measured content height, so the glass can hug it.
    private(set) var fitHeight: CGFloat?

    func desiredSize(screen: CGSize, running: Bool) -> CGSize {
        GlassSizing.size(route: navigation.top, inspector: inspector, focus: focus, running: running, screen: screen,
                         fitHeight: fitHeight)
    }

    /// Now reports its content height; a change of more than a point resizes the glass.
    func setFitHeight(_ height: CGFloat) {
        if let current = fitHeight, abs(current - height) < 1 { return }
        fitHeight = height
        onLayoutChange()
    }

    func go(_ route: GlassRoute) {
        if route.isStudio && !focus { focus = true }
        update(navigation.pushing(route))
    }

    func back() { update(navigation.goingBack()) }

    func jump(to route: GlassRoute) {
        if route.isStudio && !focus { focus = true }
        update(navigation.jumping(to: route))
    }

    func reset() {
        navigation = GlassNavigation()
        inspector = false
        sheet = nil
        toastTask?.cancel()
        toast = nil
        undo = nil
        onLayoutChange()
    }

    func setInspector(_ open: Bool) {
        let next = open && navigation.top == .now
        guard next != inspector else { return }
        inspector = next
        onLayoutChange()
    }

    func toggleInspector() { setInspector(!inspector) }

    func toggleFocus() {
        focus.toggle()
        if !focus { navigation = navigation.leavingFocus() }
        onLayoutChange()
    }

    func present(_ next: GlassSheet) { sheet = next }

    func dismissSheet() { sheet = nil }

    func confirmSheet() {
        guard let current = sheet else { return }
        sheet = nil
        current.action()
    }

    func showToast(_ text: String, undo: (() -> Void)? = nil) {
        let next = GlassToast(id: UUID(), text: text, canUndo: undo != nil)
        self.undo = undo
        toast = next
        toastTask?.cancel()
        let seconds = toastSeconds
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.hideToast(next.id)
        }
    }

    func undoToast() {
        let action = undo
        undo = nil
        toast = nil
        action?()
    }

    private func hideToast(_ id: UUID) {
        guard toast?.id == id else { return }
        toast = nil
        undo = nil
    }

    private func update(_ next: GlassNavigation) {
        navigation = next
        inspector = false
        onLayoutChange()
    }
}
