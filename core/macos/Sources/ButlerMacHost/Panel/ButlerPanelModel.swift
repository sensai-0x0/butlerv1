import AppKit
import ButlerCore
import Combine

/// Where the Butler panel appears (task-uiux 3.4). Remembered per user.
public enum PanelPlacement: String, CaseIterable, Identifiable, Sendable {
    case dockedRight, besideWindow, palette

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .dockedRight: return "Docked to the right edge"
        case .besideWindow: return "Beside the active window"
        case .palette: return "Centred command palette"
        }
    }

    private static let key = "butler.panel.placement"

    public static func stored(_ defaults: UserDefaults = .standard) -> PanelPlacement {
        defaults.string(forKey: key).flatMap(PanelPlacement.init(rawValue:)) ?? .palette
    }

    public static func store(_ placement: PanelPlacement, _ defaults: UserDefaults = .standard) {
        defaults.set(placement.rawValue, forKey: key)
    }
}

/// Tracks the frontmost app other than Butler, for "What Butler can see now" (task-uiux 5.3).
@MainActor
public final class FrontmostAppTracker: ObservableObject {
    @Published public private(set) var name: String = ""
    @Published public private(set) var bundleID: String?
    private var token: NSObjectProtocol?

    public init() {
        update(NSWorkspace.shared.frontmostApplication)
        token = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.update(app) }
        }
    }

    private func update(_ app: NSRunningApplication?) {
        guard let app, app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        name = app.localizedName ?? ""
        bundleID = app.bundleIdentifier
    }
}

/// Drives the Actions and Results regions: interpret an instruction, show the plan, confirm
/// anything that changes external state, then run it (task-uiux 6.2).
@MainActor
public final class ButlerPanelModel: ObservableObject {
    public enum Phase: Equatable {
        case idle
        case planned(PalettePlan)
        case running(String)
        case done(output: String, summary: String)
        case needsInput(String)
        case failed(String)
    }

    @Published public var instruction = ""
    @Published public private(set) var phase: Phase = .idle
    /// The last plan the user ran by hand; it can be saved as a routine (task-uiux 6.3).
    @Published public private(set) var completedPlan: PalettePlan?

    let assist: SelectionAssistController
    private let notes: LocalMarkdownNotesConnector

    public init(assist: SelectionAssistController, notes: LocalMarkdownNotesConnector) {
        self.assist = assist
        self.notes = notes
    }

    public func submit() {
        switch PaletteInterpreter.interpret(instruction, context: assist.currentContext) {
        case let .needsInput(question):
            phase = .needsInput(question)
        case let .plan(plan):
            // Read-only plans run immediately; anything that changes state waits for Continue.
            if plan.modifiesExternalState { phase = .planned(plan) } else { run(plan) }
        }
    }

    public func confirm() {
        guard case let .planned(plan) = phase else { return }
        run(plan)
    }

    public func reset() {
        instruction = ""
        phase = .idle
        completedPlan = nil
    }

    private func run(_ plan: PalettePlan) {
        Task {
            var result: AssistResult?
            var done: [String] = []
            for step in plan.steps {
                phase = .running(step.summary)
                do {
                    switch step {
                    case let .assist(action):
                        result = try await assist.runModel(action)
                    case .replaceSelection:
                        guard let current = result else { continue }
                        switch await assist.writeConfirmed(current) {
                        case .written: break
                        case .selectionChanged: return fail(ButlerCopy.applySelectionChanged)
                        case .notWritable: return fail(ButlerCopy.applyWriteFailed(app: assist.currentContext?.app ?? "This app"))
                        }
                    case let .saveNote(title):
                        guard let folder = await notes.listAuthorizedFolders().first else {
                            return fail(ButlerCopy.panelNotesFolderMissing)
                        }
                        _ = try await notes.createNote(inFolder: folder, title: title, content: result?.output ?? "")
                    }
                    done.append(step.summary)
                } catch OnDeviceModelError.unavailable {
                    return fail(ButlerCopy.resultRestrictedModel)
                } catch {
                    return fail(ButlerCopy.resultFailed)
                }
            }
            completedPlan = plan
            phase = .done(output: result?.output ?? "", summary: done.joined(separator: ". "))
        }
    }

    private func fail(_ reason: String) {
        phase = .failed(reason)
    }
}
