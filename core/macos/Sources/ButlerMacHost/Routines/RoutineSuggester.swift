import AppKit
import ButlerCore
import Combine

/// Offers a saved routine when its app becomes active or its scheduled time arrives
/// (task-uiux 6.3). It only suggests: running always goes through `RoutineRunner`.
@MainActor
public final class RoutineSuggester {
    public static let checkInterval: Duration = .seconds(60)

    private let library: RoutineLibrary
    private let assist: SelectionAssistController
    private let open: (Routine) -> Void
    private var lastOfferedID: String?
    private var timer: Task<Void, Never>?
    private var activation: NSObjectProtocol?

    public init(library: RoutineLibrary, assist: SelectionAssistController, open: @escaping (Routine) -> Void) {
        self.library = library
        self.assist = assist
        self.open = open
    }

    public func start() {
        activation = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.lastOfferedID = nil
                self?.check()
            }
        }
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.checkInterval)
                self?.check()
            }
        }
    }

    public func stop() {
        timer?.cancel()
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
    }

    func check() {
        let frontmost = NSWorkspace.shared.frontmostApplication
        guard let routine = RoutinePolicy.suggestion(
            from: library.routines,
            frontmostBundleID: frontmost?.bundleIdentifier,
            now: Date(),
            dismissedIDs: library.dismissedIDs
        ) else {
            assist.clearRoutineChip()
            return
        }
        guard routine.id != lastOfferedID else { return }
        let shown = assist.offerRoutine(
            label: ButlerCopy.routineSuggest(name: routine.name),
            appName: frontmost?.localizedName ?? "",
            onOpen: { [weak self] in self?.open(routine) },
            onDismiss: { [weak self] in self?.library.dismissSuggestion(routine) }
        )
        if shown { lastOfferedID = routine.id }
    }
}
