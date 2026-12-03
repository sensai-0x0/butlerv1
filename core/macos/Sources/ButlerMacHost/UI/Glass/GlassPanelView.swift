import ButlerCore
import SwiftUI

/// One pane of glass that stays quiet until it has something to offer. The header carries the enso
/// and two controls (pause, Focus); views slide in from the right as you go deeper; "Why?" opens a
/// column beside Now; decisions rise as sheets; Focus fills the screen and adds the Studio's tools.
struct GlassPanelView: View {
    let services: GlassServices
    @ObservedObject var state: GlassPanelState
    @ObservedObject var console: ButlerConsoleViewModel
    @ObservedObject var settings: PanelSettingsModel
    @ObservedObject var assist: SelectionAssistController
    @ObservedObject var runner: RoutineRunner
    @ObservedObject var library: RoutineLibrary
    @ObservedObject var goals: GoalsViewModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The view on screen lags `state.navigation` by one frame, so the outgoing view is told which
    /// way to leave before it goes.
    @State private var shown = GlassNavigation()
    @State private var direction: GlassNavigation.Direction = .forward

    init(services: GlassServices) {
        self.services = services
        state = services.state
        console = services.console
        settings = services.settings
        assist = services.panel.assist
        runner = services.runner
        library = services.library
        goals = services.console.goals
    }

    private var presence: EnsoPresence {
        let offering = console.activeCandidate != nil || services.routineSuggestion() != nil
        let noticing: Bool = switch assist.state {
        case .aware, .working: true
        default: false
        }
        let recording = console.chromeActivity?.mode == .building
        return EnsoPresence.resolve(paused: settings.paused, recording: recording, offering: offering, noticing: noticing)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Glass.line).frame(height: 1)
            HStack(spacing: 0) {
                if state.focus {
                    GlassSidebar(services: services)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                    Rectangle().fill(Glass.line).frame(width: 1)
                }
                stack
                if state.inspector {
                    HStack(spacing: 0) {
                        Rectangle().fill(Glass.line).frame(width: 1)
                        GlassWhyInspector(services: services)
                    }
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                }
            }
            .frame(maxHeight: .infinity)
        }
        .overlay { GlassSheetLayer(state: state) }
        .overlay { GlassToastLayer(state: state) }
        .background(GlassPane())
        .clipShape(RoundedRectangle(cornerRadius: Glass.radius, style: .continuous))
        .animation(Glass.move(reduceMotion), value: state.inspector)
        .animation(Glass.move(reduceMotion), value: state.focus)
        .onChange(of: state.navigation) { _, next in follow(next) }
        .onChange(of: console.studioSectionRequest) { _, requested in
            guard let requested else { return }
            console.studioSectionRequest = nil
            state.jump(to: requested == .goals ? .goals : .studio(requested))
        }
        .onAppear { shown = state.navigation }
    }

    private func follow(_ next: GlassNavigation) {
        direction = next.direction
        DispatchQueue.main.async {
            withAnimation(Glass.move(reduceMotion)) { shown = next }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            EnsoMark(presence: presence, size: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text("Butler").font(Glass.heading).foregroundStyle(Glass.ink)
                Text(presence.status).font(Glass.status).foregroundStyle(Glass.ink2).lineLimit(1)
                    .contentTransition(.opacity)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            Spacer()
            headerButton(settings.paused ? "play.fill" : "pause.fill",
                         label: settings.paused ? "Resume Butler" : "Pause Butler",
                         tint: settings.paused ? Glass.amber : nil, action: services.onTogglePause)
            headerButton(state.focus ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                         label: state.focus ? "Leave Focus" : "Focus: fill the screen with Butler and its Studio",
                         tint: nil, action: state.toggleFocus)
                .keyboardShortcut("f", modifiers: [.command, .control])
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .frame(height: DesignTokens.Size.glassHeaderHeight)
        .animation(Glass.move(reduceMotion), value: presence)
    }

    private func headerButton(_ symbol: String, label: String, tint: Color?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tint ?? Glass.ink2)
                .frame(width: 28, height: 28)
                .glassHover(selected: tint != nil, radius: 7)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    // MARK: Views

    private var stack: some View {
        ZStack {
            route(shown.top)
                .id(shown.top)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .transition(transition)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    /// Going deeper slides in from the right and the old view drifts left; back is the mirror.
    private var transition: AnyTransition {
        if reduceMotion { return .opacity }
        let drift = AnyTransition.offset(x: -80).combined(with: .opacity)
        return direction == .forward
            ? .asymmetric(insertion: .move(edge: .trailing), removal: drift)
            : .asymmetric(insertion: drift, removal: .move(edge: .trailing))
    }

    @ViewBuilder private func route(_ route: GlassRoute) -> some View {
        switch route {
        case .now: GlassNowView(services: services)
        case .ask: GlassAskView(services: services)
        case .routines: GlassRoutinesView(services: services)
        case let .routine(id): GlassRoutineDetailView(services: services, routineID: id)
        case .goals: GlassStudioHost(services: services, route: .goals)
        case .chrome: GlassChromeView(services: services)
        case .privacy: GlassPrivacyView(services: services)
        case .studio: GlassStudioHost(services: services, route: route)
        }
    }
}

/// Focus's sidebar: Butler's places, then the Studio's tools, each with a quiet count.
struct GlassSidebar: View {
    let services: GlassServices
    @ObservedObject var state: GlassPanelState
    @ObservedObject var console: ButlerConsoleViewModel
    @ObservedObject var library: RoutineLibrary
    @ObservedObject var goals: GoalsViewModel

    init(services: GlassServices) {
        self.services = services
        state = services.state
        console = services.console
        library = services.library
        goals = services.console.goals
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(GlassRoute.sections.enumerated()), id: \.element) { index, route in
                    // ⌘1 to ⌘5 jump between Butler's own places.
                    item(route).keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                }
                Text("Studio").font(.system(size: 11, weight: .medium)).foregroundStyle(Glass.ink2)
                    .padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 4)
                    .accessibilityAddTraits(.isHeader)
                ForEach(GlassRoute.focusSections.filter(\.isStudio), id: \.self) { item($0) }
            }
            .padding(6)
        }
        .frame(width: DesignTokens.Size.glassSidebarWidth)
    }

    private func item(_ route: GlassRoute) -> GlassNavRow {
        GlassNavRow(title: route == .now ? "Now" : route.title, count: count(route), systemImage: icon(route),
                    selected: state.navigation.top.section == route, chevron: false) {
            state.jump(to: route)
        }
    }

    private func icon(_ route: GlassRoute) -> String {
        switch route {
        case .now: "circle.dashed"
        case .routines: "arrow.triangle.branch"
        case .goals: "flag"
        case .chrome: "globe"
        case .privacy: "hand.raised"
        case let .studio(section): section.systemName
        default: "circle"
        }
    }

    private func count(_ route: GlassRoute) -> String? {
        switch route {
        case .now: console.activeCandidate == nil ? nil : "1"
        case .routines: library.routines.isEmpty ? nil : "\(library.routines.count)"
        case .goals: goals.enabled && goals.decisionCount > 0 ? "\(goals.decisionCount)" : nil
        case .chrome: library.chromeDrafts.isEmpty ? nil : "\(library.chromeDrafts.count)"
        case .studio(.activity): console.auditEvents.isEmpty ? nil : "\(console.auditEvents.count)"
        default: nil
        }
    }
}

/// Goals and the Studio's tools, hosted inside the glass with the panel's header and back button.
struct GlassStudioHost: View {
    let services: GlassServices
    let route: GlassRoute
    @ObservedObject var state: GlassPanelState
    @ObservedObject var console: ButlerConsoleViewModel

    init(services: GlassServices, route: GlassRoute) {
        self.services = services
        self.route = route
        state = services.state
        console = services.console
    }

    var body: some View {
        VStack(spacing: 0) {
            if !state.focus {
                GlassViewHeader(backTitle: state.navigation.backTitle, title: route.title, onBack: state.back)
            }
            ScrollView {
                content
                    .padding(.horizontal, state.focus ? DesignTokens.Spacing.s6 : DesignTokens.Spacing.s4)
                    .padding(.vertical, state.focus ? DesignTokens.Spacing.s5 : DesignTokens.Spacing.s3)
                    .frame(maxWidth: DesignTokens.Size.contentMaxWidth, alignment: .leading)
                    .frame(maxWidth: .infinity)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if route == .goals { GoalMessageBar(goals: console.goals) }
            }
        }
        .onAppear {
            // The Studio's tools share one view-model tab; keep it in step with the tool on screen.
            if case let .studio(section) = route {
                console.selectedTab = StudioNavigation.tab(selecting: section, current: console.selectedTab)
            }
        }
        .onChange(of: console.selectedTab) { _, tab in
            // A plan prepared elsewhere moves the person to the workflow, as the Studio did.
            if case let .studio(section) = route,
               StudioNavigation.section(afterTabChange: tab, current: section) != section {
                state.jump(to: .studio(.workflow))
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch route {
        case .goals:
            GoalsSection(goals: console.goals)
        case .studio(.workflow):
            WorkflowSection(viewModel: console)
        case .studio(.reflection):
            ActiveReflectionView(viewModel: console)
        case .studio(.library):
            LibrarySection(viewModel: console) { blueprint in
                state.jump(to: .goals)
                console.goals.requestStart(blueprintID: blueprint.id)
            }
        case .studio(.activity):
            ActivitySection(viewModel: console)
        case .studio(.settings):
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s4) {
                ButlerCard {
                    PanelSettingsView(settings: services.settings, policy: services.assist.policy)
                }
                SettingsSection(viewModel: console)
            }
        default:
            EmptyView()
        }
    }
}
