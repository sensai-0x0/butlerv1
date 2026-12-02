import ButlerCore
import Foundation
import Testing
@testable import ButlerMacHostKit

/// Characterization of the Studio sidebar and breadcrumbs (guided-goals G0.3.1), pinned before the
/// console view was split so the refactor cannot change navigation.
@Suite("Studio navigation")
struct StudioNavigationTests {
    typealias Tab = ButlerConsoleViewModel.ConsoleTab

    @Test("sidebar lists workspace sections before system sections, in a fixed order")
    func sidebarOrder() {
        let workspace = StudioSection.allCases.filter { $0.group == .workspace }
        let system = StudioSection.allCases.filter { $0.group == .system }
        #expect(workspace == [.workflow, .reflection, .goals, .library, .activity])
        #expect(system == [.settings])
        #expect(StudioSection.allCases.map(\.title) == ["Workflow", "Active Reflection", "Goals", "Library", "Activity", "Settings"])
    }

    @Test("workflow breadcrumbs follow the Source → Plan → Review step")
    func workflowBreadcrumbs() {
        #expect(StudioNavigation.breadcrumb(section: .workflow, tab: .capture) == "Workflow / Source")
        #expect(StudioNavigation.breadcrumb(section: .workflow, tab: .proposal) == "Workflow / Plan")
        #expect(StudioNavigation.breadcrumb(section: .workflow, tab: .review) == "Workflow / Review")
        #expect(StudioNavigation.breadcrumb(section: .workflow, tab: .library) == "Workflow")
    }

    @Test("other sections have fixed breadcrumbs")
    func otherBreadcrumbs() {
        #expect(StudioNavigation.breadcrumb(section: .library, tab: .library) == "Library")
        #expect(StudioNavigation.breadcrumb(section: .activity, tab: .audit) == "Activity / Local audit")
        #expect(StudioNavigation.breadcrumb(section: .settings, tab: .audit) == "Settings")
        #expect(StudioNavigation.breadcrumb(section: .goals, tab: .capture) == "Goals")
        #expect(StudioNavigation.breadcrumb(section: .reflection, tab: .review) == "Active Reflection")
    }

    @Test("selecting a section sets the view-model tab the way the console always has")
    func selectingSections() {
        #expect(StudioNavigation.tab(selecting: .workflow, current: .library) == .capture)
        #expect(StudioNavigation.tab(selecting: .workflow, current: .audit) == .capture)
        #expect(StudioNavigation.tab(selecting: .workflow, current: .review) == .review)
        #expect(StudioNavigation.tab(selecting: .library, current: .capture) == .library)
        #expect(StudioNavigation.tab(selecting: .activity, current: .capture) == .audit)
        #expect(StudioNavigation.tab(selecting: .settings, current: .capture) == .audit)
        #expect(StudioNavigation.tab(selecting: .goals, current: .proposal) == .proposal)
        #expect(StudioNavigation.tab(selecting: .reflection, current: .review) == .review)
    }

    @Test("a workflow tab change pulls the studio back to the Workflow section")
    func tabChangesSection() {
        for tab in [Tab.capture, .proposal, .review] {
            #expect(StudioNavigation.section(afterTabChange: tab, current: .library) == .workflow)
        }
        #expect(StudioNavigation.section(afterTabChange: .library, current: .library) == .library)
        #expect(StudioNavigation.section(afterTabChange: .audit, current: .goals) == .goals)
    }
}
