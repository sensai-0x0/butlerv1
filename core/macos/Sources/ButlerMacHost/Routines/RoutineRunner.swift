import AppKit
import ButlerCore
import Combine

/// Runs a routine only after the user has approved its current scope, and asks for the
/// event-control consent the first time a routine edits another app (task-uiux 6.3, 5.2).
@MainActor
public final class RoutineRunner: ObservableObject {
    public enum Phase: Equatable {
        case idle
        /// First run or changed scope: show exactly what it will touch.
        case confirmScope(Routine, firstRun: Bool)
        /// First routine that edits another app.
        case confirmEventControl(Routine)
        case running(Routine, step: String)
        case finished(Routine, output: String)
        case failed(Routine, reason: String)
    }

    @Published public private(set) var phase: Phase = .idle

    private let library: RoutineLibrary
    private let assist: SelectionAssistController
    private let notes: LocalMarkdownNotesConnector
    private let validator = SafeValidator()
    private let clock: ClockPort

    public init(library: RoutineLibrary, assist: SelectionAssistController,
                notes: LocalMarkdownNotesConnector, clock: ClockPort = SystemClock()) {
        self.library = library
        self.assist = assist
        self.notes = notes
        self.clock = clock
    }

    /// Entry point from a suggestion chip or the Run button. Never runs without approval
    /// of the current scope.
    public func start(_ routine: Routine) {
        if RoutinePolicy.needsConfirmation(routine) {
            phase = .confirmScope(routine, firstRun: routine.confirmedScopeHash == nil)
        } else {
            proceedPastScope(routine)
        }
    }

    public func approveScope() {
        guard case let .confirmScope(routine, _) = phase else { return }
        let approved = RoutinePolicy.confirmed(routine)
        Task {
            await library.save(approved)
            proceedPastScope(approved)
        }
    }

    public func approveEventControl() {
        guard case let .confirmEventControl(routine) = phase else { return }
        Task {
            await library.grantEventControl()
            run(routine)
        }
    }

    public func cancel() {
        phase = .idle
    }

    private func proceedPastScope(_ routine: Routine) {
        if RoutinePolicy.requiresEventControl(routine), !library.hasEventControlConsent {
            phase = .confirmEventControl(routine)
        } else {
            run(routine)
        }
    }

    private func run(_ routine: Routine) {
        Task {
            var result: AssistResult?
            for step in routine.steps {
                phase = .running(routine, step: step.summary)
                if let reason = await perform(step, result: &result) {
                    phase = .failed(routine, reason: reason)
                    return
                }
            }
            await library.save(RoutinePolicy.recordRun(routine, atMs: clock.nowMs()))
            await library.record(app: appLabel(routine), summary: ButlerCopy.routineRan(name: routine.name))
            await library.audit("routine.run", "Ran routine \(routine.name) (\(routine.steps.count) steps)")
            phase = .finished(routine, output: result?.output ?? "")
        }
    }

    /// Performs one step; returns a failure reason, or nil on success.
    private func perform(_ step: RoutineStep, result: inout AssistResult?) async -> String? {
        switch step {
        case let .openApp(bundleID, name):
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
                return ButlerCopy.routineAppMissing(app: name)
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            do { _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration) } catch {
                return ButlerCopy.routineAppOpenFailed(app: name)
            }
        case let .openURL(raw):
            guard let url = try? validator.validateURL(raw) else { return ButlerCopy.routineLinkRejected }
            NSWorkspace.shared.open(url)
        case let .assist(action):
            do { result = try await assist.runModel(action) } catch OnDeviceModelError.unavailable {
                return assist.currentContext == nil ? PaletteInterpreter.noSelectionQuestion : ButlerCopy.resultRestrictedModel
            } catch {
                return ButlerCopy.resultFailed
            }
        case .replaceSelection:
            guard let current = result else { return ButlerCopy.resultFailed }
            switch await assist.writeConfirmed(current) {
            case .written: break
            case .selectionChanged: return ButlerCopy.applySelectionChanged
            case .notWritable: return ButlerCopy.applyWriteFailed(app: assist.currentContext?.app ?? "This app")
            }
        case let .saveNote(title):
            guard let folder = await notes.listAuthorizedFolders().first else { return ButlerCopy.panelNotesFolderMissing }
            do { _ = try await notes.createNote(inFolder: folder, title: title, content: result?.output ?? "") } catch {
                return ButlerCopy.routineNoteFailed
            }
        }
        return nil
    }

    private func appLabel(_ routine: Routine) -> String {
        if case let .app(_, name) = routine.trigger { return name }
        return "Butler"
    }
}
