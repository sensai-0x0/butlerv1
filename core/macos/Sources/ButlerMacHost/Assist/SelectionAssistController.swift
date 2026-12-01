import AppKit
import ButlerCore
import Combine
import os

private let assistLogger = Logger(subsystem: "com.metacogna.butler", category: "assist")

/// Phase 1 selection assistant (task-uiux 6.1). Feeds Accessibility events through the pure
/// `InteractionReducer` and renders whatever state results into the chip/card layers.
@MainActor
public final class SelectionAssistController: ObservableObject, CardActions {
    public static let undoWindow: Duration = .seconds(8)

    @Published public private(set) var state: InteractionState = .dormant
    @Published public private(set) var privacy: PrivacyStatus = .localOnly
    @Published public private(set) var history: [AppliedChange] = []

    public let permission: AccessibilityPermission
    public let policy: AppPolicy
    public var shortcutLabel: () -> String = { "⌥Space" }
    /// Called when the hotkey is pressed with nothing to act on (opens the Butler panel).
    public var onOpenPanel: (() -> Void)?
    /// Called after a change is written, for history (never receives the text itself).
    public var onApplied: ((_ app: String) -> Void)?
    private var routineChipShown = false

    private let reducer = InteractionReducer()
    private let reader: AccessibilityReader
    private let model: AssistModelPort
    private let layers = LayerCoordinator()
    private let announcer = Announcer()
    private let clock: ClockPort
    private let axQueue = DispatchQueue(label: "com.metacogna.butler.ax-write", qos: .userInitiated)

    private var snapshot: SelectionSnapshot?
    private var suppressed: Set<String> = []
    private var paused = false
    private var lastAction: AssistAction?
    private var undoTask: Task<Void, Never>?
    private var permissionWatch: AnyCancellable?

    public init(
        permission: AccessibilityPermission,
        policy: AppPolicy,
        model: AssistModelPort = OnDeviceModelClient(),
        clock: ClockPort = SystemClock()
    ) {
        self.permission = permission
        self.policy = policy
        self.model = model
        self.clock = clock
        self.reader = AccessibilityReader(policy: policy)
        precondition(!model.privacy.allowsOffDevice, "Phase 1 selection actions must run on device")
        wire()
    }

    public func start() {
        reader.start()
        permissionWatch = permission.$isTrusted.removeDuplicates().sink { [weak self] trusted in
            guard let self else { return }
            if trusted { self.reader.refresh() } else { self.send(.permissionRevoked) }
        }
    }

    public func setPaused(_ value: Bool) {
        paused = value
        privacy = value ? .paused : .localOnly
        if value { send(.pause) } else { reader.refresh() }
    }

    /// Global hotkey: open the card for the current context, or the Butler panel otherwise.
    public func hotkeyPressed() {
        guard !paused else { return }
        if snapshot != nil, state.context != nil {
            send(.hotkey)
        } else {
            onOpenPanel?()
        }
    }

    /// The selection Butler can currently act on, if any.
    public var currentContext: ContextObject? { snapshot?.context }

    /// Runs an action on the current selection with the on-device model (used by the palette).
    public func runModel(_ action: AssistAction) async throws -> AssistResult {
        guard let text = snapshot?.context.textBlock?.text else { throw OnDeviceModelError.unavailable }
        guard case .available = await model.availability() else { throw OnDeviceModelError.unavailable }
        return AssistResult(action: action, original: text, output: try await model.run(action, text: text))
    }

    /// Writes an already-confirmed result over the current selection and records it for Undo.
    public func writeConfirmed(_ result: AssistResult) async -> SelectionReading.WriteResult {
        guard let snap = snapshot else { return .selectionChanged }
        let outcome = await withCheckedContinuation { continuation in
            axQueue.async {
                continuation.resume(returning: SelectionReading.replace(
                    in: snap.element, range: snap.range, expected: result.original, with: result.output
                ))
            }
        }
        if outcome == .written { recordApplied(result, snapshot: snap) }
        return outcome
    }

    /// "Don't help in {App}" from the chip's context menu (task-uiux 5.5).
    public func disableCurrentApp() {
        guard let bundleID = snapshot?.context.bundleID ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return }
        policy.setEnabled(false, bundleID: bundleID)
        snapshot = nil
        send(.appDisabled)
        reader.refresh()
    }

    /// Shows a routine suggestion chip when no selection chip or card is active, keeping
    /// one chip per context (task-uiux 3.2, 6.3). Returns whether it was shown.
    @discardableResult
    public func offerRoutine(label: String, appName: String, onOpen: @escaping () -> Void, onDismiss: @escaping () -> Void) -> Bool {
        guard !paused else { return false }
        switch state {
        case .offering, .working: return false
        case .dormant, .aware: break
        }
        routineChipShown = true
        layers.showChip(style: .neutral, shortcut: shortcutLabel(), appName: appName, anchor: nil, label: label,
                        onOpen: { [weak self] in self?.clearRoutineChip(); onOpen() },
                        onDisableApp: { [weak self] in self?.clearRoutineChip(); onDismiss() })
        announcer.announce(label)
        return true
    }

    public func clearRoutineChip() {
        guard routineChipShown else { return }
        routineChipShown = false
        if case .offering = state { return }
        layers.hideChip()
    }

    public func forgetSession() {
        history = []
        suppressed = []
        snapshot = nil
        send(.finish)
    }

    // MARK: Event intake

    private func wire() {
        reader.onSelection = { [weak self] read in self?.handle(read) }
        reader.onContextChanged = { [weak self] in
            guard let self else { return }
            if self.privacy == .sensitive { self.privacy = .localOnly }
            self.send(.contextChanged)
        }
        reader.onTyping = { [weak self] in self?.announcer.noteTyping() }
        layers.onCardEscape = { [weak self] in self?.send(.escape) }
    }

    private func handle(_ read: SelectionRead) {
        guard !paused else { return }
        switch read {
        case .none:
            send(.contextChanged)
        case .sensitive:
            privacy = .sensitive
            snapshot = nil
            send(.sensitiveContentDetected)
        case let .selection(snap):
            if privacy == .sensitive { privacy = .localOnly }
            if case .working = state { return }
            snapshot = snap
            send(.contextDetected(snap.context))
            send(.trigger(.settledSelection, snap.context))
        }
    }

    private func send(_ event: InteractionEvent) {
        let next = reducer.reduce(state, event, suppressed: suppressed)
        guard next != state else { return }
        let previous = state
        state = next
        render(from: previous)
    }

    // MARK: Rendering

    private func render(from previous: InteractionState) {
        switch state {
        case .dormant, .aware:
            layers.hideAll()
            if case .working = previous { undoTask?.cancel() }
        case let .offering(_, style):
            layers.hideCard()
            layers.showChip(
                style: style,
                shortcut: shortcutLabel(),
                appName: snapshot?.context.app ?? "",
                anchor: snapshot?.anchor,
                onOpen: { [weak self] in self?.send(.openChip) },
                onDisableApp: { [weak self] in self?.disableCurrentApp() }
            )
            if case .offering = previous {} else { announcer.announce(ButlerCopy.contextDetected) }
        case let .working(session):
            guard let ctx = session.context else {
                layers.hideAll()
                onOpenPanel?()
                send(.finish)
                return
            }
            let focus: Bool
            if case .working = previous { focus = false } else { focus = true }
            layers.showCard(
                CardView(context: ctx, result: session.result, privacy: privacy, actions: self),
                anchor: snapshot?.anchor,
                focus: focus
            )
        }
    }

    // MARK: CardActions

    func perform(_ action: AssistAction) {
        lastAction = action
        guard permission.isTrusted else { return send(.resultChanged(.restricted(.accessibilityPermission))) }
        guard let text = snapshot?.context.textBlock?.text else {
            return send(.resultChanged(.failed(reason: ButlerCopy.failureReadField)))
        }
        send(.resultChanged(.thinking(action)))
        announcer.announce("\(action.title). \(ButlerCopy.resultThinking)")
        Task { [model] in
            guard case .available = await model.availability() else {
                return send(.resultChanged(.restricted(.onDeviceModelUnavailable)))
            }
            do {
                let output = try await model.run(action, text: text)
                guard case .working = state else { return }
                send(.resultChanged(.ready(AssistResult(action: action, original: text, output: output))))
                announcer.announce(ButlerCopy.resultReady)
            } catch {
                assistLogger.error("Assist action failed: \(String(describing: type(of: error)), privacy: .public)")
                send(.resultChanged(.failed(reason: ButlerCopy.resultFailed)))
            }
        }
    }

    func apply(_ result: AssistResult) {
        guard let snap = snapshot else { return }
        layers.confirm(
            title: ButlerCopy.applyConfirm,
            scope: "\(ButlerCopy.contextLabelSelection), \(snap.context.app)",
            segments: result.diff,
            destructive: false,
            onConfirm: { [weak self] in self?.write(result, snapshot: snap) },
            onCancel: {}
        )
    }

    private func write(_ result: AssistResult, snapshot snap: SelectionSnapshot) {
        axQueue.async { [weak self] in
            let outcome = SelectionReading.replace(in: snap.element, range: snap.range, expected: result.original, with: result.output)
            Task { @MainActor in self?.finishWrite(outcome, result: result, snapshot: snap) }
        }
    }

    private func finishWrite(_ outcome: SelectionReading.WriteResult, result: AssistResult, snapshot snap: SelectionSnapshot) {
        switch outcome {
        case .written:
            let change = recordApplied(result, snapshot: snap)
            send(.resultChanged(.applied(change)))
            scheduleUndoExpiry()
        case .selectionChanged:
            send(.resultChanged(.failed(reason: ButlerCopy.applySelectionChanged)))
        case .notWritable:
            send(.resultChanged(.failed(reason: ButlerCopy.applyWriteFailed(app: snap.context.app))))
        }
    }

    @discardableResult
    private func recordApplied(_ result: AssistResult, snapshot snap: SelectionSnapshot) -> AppliedChange {
        let change = AppliedChange(
            contextVersion: snap.context.versionKey,
            originalText: result.original,
            originalRange: [snap.range.location, snap.range.length],
            replacement: result.output,
            appliedAtMs: clock.nowMs()
        )
        history.append(change)
        onApplied?(snap.context.app)
        layers.flash(over: snap.anchor)
        announcer.announce(ButlerCopy.applyDone)
        return change
    }

    private func scheduleUndoExpiry() {
        undoTask?.cancel()
        undoTask = Task { [weak self] in
            try? await Task.sleep(for: Self.undoWindow)
            guard !Task.isCancelled, let self, case .working(let s) = self.state, case .applied = s.result else { return }
            self.send(.finish)
        }
    }

    public func undo() {
        guard let snap = snapshot, let change = history.last else { return }
        let range = CFRange(location: change.replacementRange[0], length: change.replacementRange[1])
        axQueue.async { [weak self] in
            let outcome = SelectionReading.restore(in: snap.element, range: range, expected: change.replacement, with: change.originalText)
            Task { @MainActor in
                guard let self else { return }
                if outcome == .written {
                    self.history.removeLast()
                    self.announcer.announce(ButlerCopy.applyUndone)
                    self.send(.finish)
                } else {
                    self.send(.resultChanged(.failed(reason: ButlerCopy.applySelectionChanged)))
                }
            }
        }
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func discard() { send(.finish) }

    func retry() {
        if let lastAction { perform(lastAction) } else { send(.resultChanged(.idle)) }
    }

    func resolve(_ restriction: Restriction) {
        if restriction == .accessibilityPermission { permission.openSystemSettings() }
    }

    func dismissSuggestion() {
        if let key = state.context?.versionKey { suppressed.insert(key) }
        send(.dismiss)
    }
}
