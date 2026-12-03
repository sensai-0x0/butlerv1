import ButlerCore
import ButlerIntelligenceHost
import Foundation

/// Everything the glass panel reads or asks for, gathered once by the controller. Views take the
/// objects they observe from here; every effect goes through the same models the rest of Butler uses.
@MainActor
final class GlassServices {
    let state: GlassPanelState
    let console: ButlerConsoleViewModel
    let panel: ButlerPanelModel
    let settings: PanelSettingsModel
    let tracker: FrontmostAppTracker
    let library: RoutineLibrary
    let runner: RoutineRunner
    let conversation: ConversationViewModel
    let runtime: IntelligenceRuntimeController
    let goalCenter: SuggestedGoalCenter
    let lessons: LessonCenter
    let supervisor: SupervisorController

    /// Actions only the app delegate can take (pause, candidate decisions, the Chrome guide).
    var onTogglePause: () -> Void = {}
    var onAcceptCandidate: () -> Void = {}
    var onDismissCandidate: () -> Void = {}
    var onClose: () -> Void = {}

    var assist: SelectionAssistController { panel.assist }

    init(state: GlassPanelState, console: ButlerConsoleViewModel, panel: ButlerPanelModel,
         settings: PanelSettingsModel, tracker: FrontmostAppTracker, library: RoutineLibrary,
         runner: RoutineRunner, conversation: ConversationViewModel, runtime: IntelligenceRuntimeController,
         goalCenter: SuggestedGoalCenter, lessons: LessonCenter, supervisor: SupervisorController) {
        self.state = state
        self.console = console
        self.panel = panel
        self.settings = settings
        self.tracker = tracker
        self.library = library
        self.runner = runner
        self.conversation = conversation
        self.runtime = runtime
        self.goalCenter = goalCenter
        self.lessons = lessons
        self.supervisor = supervisor
    }

    /// The routine Butler would offer for the frontmost app right now, if any.
    func routineSuggestion(now: Date = Date()) -> Routine? {
        RoutinePolicy.suggestion(
            from: library.routines,
            frontmostBundleID: tracker.bundleID,
            now: now,
            dismissedIDs: library.dismissedIDs
        )
    }
}
