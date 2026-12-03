import Combine
import Foundation

/// State of one Butler bar. Platform-free: the host supplies context and carries out intents.
///
/// Esc closes without dismissing or teaching anything. "Not now" hides an item for this
/// session and keeps the bar open, so it shrinks to fit what is left.
@MainActor
public final class QuickBarModel: ObservableObject {
    @Published public var query = "" {
        didSet { if query != oldValue { refreshResults() } }
    }
    @Published public private(set) var context = QuickBarContext()
    @Published public private(set) var results: [QuickBarResult] = []
    @Published public private(set) var selection = 0
    @Published public private(set) var showReason = false
    /// Bumps every time the bar opens, so the view can replay its entrance.
    @Published public private(set) var presentation = 0
    @Published private var snoozed: Set<String> = []

    private let perform: (QuickBarIntent) -> Void
    private let close: () -> Void

    public init(perform: @escaping (QuickBarIntent) -> Void, close: @escaping () -> Void) {
        self.perform = perform
        self.close = close
    }

    // MARK: Derived state

    public var isTyping: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    public var item: QuickBarItem? { QuickBarPlanner.item(for: context, snoozed: snoozed) }
    public var rowVisible: Bool { isTyping ? !results.isEmpty : item != nil }
    public var selectedResult: QuickBarResult? { results.indices.contains(selection) ? results[selection] : nil }

    public var presence: QuickBarPresence {
        if context.paused { return .paused }
        return item?.kind == .suggestion ? .offering : .idle
    }

    /// The bar is as tall as its content: the input, plus one row when there is one.
    public func contentHeight(input: Double, item: Double) -> Double {
        rowVisible ? input + item : input
    }

    // MARK: Lifecycle

    public func present(_ context: QuickBarContext) {
        self.context = context
        query = ""
        results = []
        selection = 0
        showReason = false
        presentation += 1
    }

    /// Live refresh while open; keeps what the user typed.
    public func update(_ context: QuickBarContext) {
        guard context != self.context else { return }
        self.context = context
        refreshResults()
    }

    // MARK: Intents

    /// Return: run the selected match while typing, otherwise the item's primary action.
    public func submit() {
        if isTyping {
            guard let result = selectedResult else { return }
            finish(with: result.intent)
        } else if let primary = item?.primary {
            run(primary)
        }
    }

    public func run(_ action: QuickBarAction) {
        guard action.role == .dismiss else {
            if let intent = action.intent { finish(with: intent) }
            return
        }
        if let id = item?.id { snoozed.insert(id) }
        showReason = false
        if let intent = action.intent { perform(intent) }
    }

    public func move(by offset: Int) {
        guard !results.isEmpty else { return }
        let count = results.count
        selection = ((selection + offset) % count + count) % count
    }

    public func toggleReason() {
        guard !isTyping, item?.reason != nil else { return }
        showReason.toggle()
    }

    public func cancel() {
        close()
    }

    public func openApp() {
        finish(with: .openApp)
    }

    // MARK: Private

    private func finish(with intent: QuickBarIntent) {
        perform(intent)
        close()
    }

    private func refreshResults() {
        results = QuickBarPlanner.results(query: query, context: context)
        selection = 0
        showReason = false
    }
}
