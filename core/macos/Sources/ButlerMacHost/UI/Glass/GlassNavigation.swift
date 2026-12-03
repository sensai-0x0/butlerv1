import CoreGraphics
import Foundation

/// One view in the glass panel. Sections sit one step from Now; a routine sits under Routines.
/// Studio sections only appear in Focus, where the panel fills the screen.
enum GlassRoute: Hashable {
    case now, ask, routines, routine(String), goals, chrome, privacy
    case studio(StudioSection)

    /// The panel's own sections, in sidebar order.
    static let sections: [GlassRoute] = [.now, .routines, .goals, .chrome, .privacy]
    /// Every sidebar entry in Focus: the panel's sections, then the Studio's tools.
    static let focusSections: [GlassRoute] = sections + [
        .studio(.workflow), .studio(.reflection), .studio(.library), .studio(.activity), .studio(.settings)
    ]

    var title: String {
        switch self {
        case .now: "Butler"
        case .ask: "Ask"
        case .routines: "Routines"
        case .routine: "Routine"
        case .goals: "Goals"
        case .chrome: "From Chrome"
        case .privacy: "Privacy & sites"
        case let .studio(section): section.title
        }
    }

    /// Goals and Studio tools need room for a document or a table.
    var isWide: Bool {
        switch self {
        case .goals, .studio: true
        default: false
        }
    }

    var isStudio: Bool {
        if case .studio = self { return true }
        return false
    }

    /// The sidebar entry this view belongs to.
    var section: GlassRoute {
        switch self {
        case .ask: .now
        case .routine: .routines
        default: self
        }
    }

    fileprivate var order: Int {
        GlassRoute.focusSections.firstIndex(of: section) ?? 0
    }
}

/// The stack of views in the panel. Going deeper slides in from the right; back slides out.
/// Every change returns a new value, so the view can animate between two known states.
struct GlassNavigation: Equatable {
    enum Direction: Equatable { case forward, backward }

    let path: [GlassRoute]
    let direction: Direction

    init(path: [GlassRoute] = [.now], direction: Direction = .forward) {
        self.path = path.isEmpty ? [.now] : path
        self.direction = direction
    }

    var top: GlassRoute { path[path.count - 1] }

    /// The title on the back button, or nil on Now.
    var backTitle: String? {
        path.count > 1 ? path[path.count - 2].title : nil
    }

    func pushing(_ route: GlassRoute) -> GlassNavigation {
        if route == .now { return GlassNavigation(path: [.now], direction: .backward) }
        if GlassRoute.focusSections.contains(route) || route == .ask {
            return GlassNavigation(path: [.now, route], direction: .forward)
        }
        return GlassNavigation(path: path + [route], direction: .forward)
    }

    func goingBack() -> GlassNavigation {
        guard path.count > 1 else { return self }
        return GlassNavigation(path: Array(path.dropLast()), direction: .backward)
    }

    /// A sidebar choice: slides forward or back depending on where the section sits.
    func jumping(to route: GlassRoute) -> GlassNavigation {
        let direction: Direction = route.order >= top.order ? .forward : .backward
        let path: [GlassRoute] = route == .now ? [.now] : [.now, route]
        return GlassNavigation(path: path, direction: direction)
    }

    /// Studio tools need the full screen, so leaving Focus returns to Now.
    func leavingFocus() -> GlassNavigation {
        path.contains(where: \.isStudio) ? GlassNavigation(path: [.now], direction: .backward) : self
    }
}

/// How much room the glass takes. Room grows with the work: 380 for Now, 640 for a goal or a
/// running routine, plus 280 when "Why?" is open on a compact view, and the whole screen in Focus.
enum GlassSizing {
    static let margin: CGFloat = 12
    /// The shortest the glass gets, so a quiet Now still reads as a panel.
    static let minHeight: CGFloat = 300
    /// "Why?" needs room for its sentence, dots, numbers and note.
    static let inspectorMinHeight: CGFloat = 420

    /// `fitHeight` is Now's measured content height. Now hugs it; other views scroll at full height.
    static func size(route: GlassRoute, inspector: Bool, focus: Bool, running: Bool, screen: CGSize,
                     fitHeight: CGFloat? = nil) -> CGSize {
        let maxWidth = screen.width - margin * 2
        let maxHeight = screen.height - margin * 2
        if focus { return CGSize(width: maxWidth, height: maxHeight) }
        let wide = route.isWide || running
        var width = wide ? DesignTokens.Size.glassWideWidth : DesignTokens.Size.glassWidth
        if inspector && !wide { width += DesignTokens.Size.glassInspectorWidth }
        var height = DesignTokens.Size.glassHeight
        if route == .now, !running, let fitHeight {
            let floor = inspector ? inspectorMinHeight : minHeight
            let content = (fitHeight + DesignTokens.Size.glassHeaderHeight + 1).rounded(.up)
            height = min(max(content, floor), DesignTokens.Size.glassHeight)
        }
        return CGSize(width: min(width, maxWidth), height: min(height, maxHeight))
    }
}

/// What the enso mark says. The same five states appear in the menu bar, the panel and Chrome.
enum EnsoPresence: Equatable {
    case listening, noticed, offering, recording, paused

    /// Paused wins, then recording, then an offer, then noticing.
    static func resolve(paused: Bool, recording: Bool, offering: Bool, noticing: Bool) -> EnsoPresence {
        if paused { return .paused }
        if recording { return .recording }
        if offering { return .offering }
        if noticing { return .noticed }
        return .listening
    }

    /// How much of the ring is drawn.
    var arc: CGFloat {
        switch self {
        case .listening: 0.74
        case .noticed: 0.9
        case .offering, .recording: 1
        case .paused: 0.58
        }
    }

    var status: String {
        switch self {
        case .listening: "Listening"
        case .noticed: "Noticed something"
        case .offering: "1 suggestion"
        case .recording: "Recording a routine"
        case .paused: "Paused. Nothing is observed."
        }
    }
}
