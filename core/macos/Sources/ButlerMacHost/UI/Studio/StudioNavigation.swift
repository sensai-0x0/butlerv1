import Foundation

/// The Studio's sidebar sections, in display order. Adding a section is one case here plus one
/// view in `ButlerConsoleView.content`.
enum StudioSection: String, CaseIterable, Identifiable, Equatable {
    case workflow
    case reflection
    case goals
    case library
    case activity
    case settings

    enum Group: Equatable { case workspace, system }

    var id: String { rawValue }

    var group: Group { self == .settings ? .system : .workspace }

    var title: String {
        switch self {
        case .workflow: "Workflow"
        case .reflection: "Active Reflection"
        case .goals: "Goals"
        case .library: "Library"
        case .activity: "Activity"
        case .settings: "Settings"
        }
    }

    var systemName: String {
        switch self {
        case .workflow: "sparkles.rectangle.stack"
        case .reflection: "list.bullet.clipboard"
        case .goals: "flag.checkered"
        case .library: "square.stack.3d.up"
        case .activity: "list.bullet.rectangle"
        case .settings: "slider.horizontal.3"
        }
    }
}

/// Pure navigation rules for the Studio, kept out of the view so they can be tested.
enum StudioNavigation {
    typealias Tab = ButlerConsoleViewModel.ConsoleTab

    private static func isWorkflowTab(_ tab: Tab) -> Bool {
        tab == .capture || tab == .proposal || tab == .review
    }

    static func breadcrumb(section: StudioSection, tab: Tab) -> String {
        switch section {
        case .workflow:
            switch tab {
            case .capture: "Workflow / Source"
            case .proposal: "Workflow / Plan"
            case .review: "Workflow / Review"
            default: "Workflow"
            }
        case .reflection: "Active Reflection"
        case .goals: "Goals"
        case .library: "Library"
        case .activity: "Activity / Local audit"
        case .settings: "Settings"
        }
    }

    /// The view-model tab after the user picks `section` in the sidebar.
    static func tab(selecting section: StudioSection, current: Tab) -> Tab {
        switch section {
        case .workflow: isWorkflowTab(current) ? current : .capture
        case .goals, .reflection: current
        case .library: .library
        case .activity, .settings: .audit
        }
    }

    /// The section to show after the view model moves to `tab` (e.g. a plan was prepared).
    static func section(afterTabChange tab: Tab, current: StudioSection) -> StudioSection {
        isWorkflowTab(tab) ? .workflow : current
    }
}
