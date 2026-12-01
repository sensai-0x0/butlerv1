import Foundation

/// Swift mirror of `shared/schemas/ContextObject.schema.json`.
/// Text is only populated for an explicit selection or approved field.
public struct ContextObject: Codable, Equatable, Sendable {
    public enum Surface: String, Codable, Sendable {
        case editableText = "editable_text"
        case staticText = "static_text"
        case webContent = "web_content"
        case composeWindow = "compose_window"
        case document
        case unknown
    }

    public enum LikelyTask: String, Codable, Sendable {
        case emailReply = "email_reply"
        case summarize, rewrite, extract, compare, fill, organize, automate, unknown
    }

    public enum Retention: String, Codable, Sendable {
        case sessionOnly = "session_only"
        case taskOnly = "task_only"
    }

    public struct TextBlock: Codable, Equatable, Sendable {
        public enum Role: String, Codable, Sendable {
            case editableText = "editable_text"
            case staticText = "static_text"
            case secureText = "secure_text"
        }

        public enum Scope: String, Codable, Sendable {
            case selection, field
        }

        public var id: String
        public var role: Role
        public var contentScope: Scope
        public var text: String?
        public var caret: Int?
        public var selection: [Int]?

        enum CodingKeys: String, CodingKey {
            case id, role, text, caret, selection
            case contentScope = "content_scope"
        }

        public init(id: String, role: Role, contentScope: Scope, text: String?, caret: Int? = nil, selection: [Int]? = nil) {
            self.id = id
            self.role = role
            self.contentScope = contentScope
            self.text = text
            self.caret = caret
            self.selection = selection
        }

        /// Copy without text, used whenever content is sensitive or not yet approved.
        public func redacted() -> TextBlock {
            TextBlock(id: id, role: role, contentScope: contentScope, text: nil, caret: caret, selection: selection)
        }
    }

    public struct UIContext: Codable, Equatable, Sendable {
        public var windowTitle: String?
        public var visibleElements: [String]
        public var likelyTask: LikelyTask?

        enum CodingKeys: String, CodingKey {
            case windowTitle = "window_title"
            case visibleElements = "visible_elements"
            case likelyTask = "likely_task"
        }

        public init(windowTitle: String? = nil, visibleElements: [String] = [], likelyTask: LikelyTask? = nil) {
            self.windowTitle = windowTitle
            self.visibleElements = Array(visibleElements.prefix(32))
            self.likelyTask = likelyTask
        }
    }

    public struct Privacy: Codable, Equatable, Sendable {
        public var redactedFields: [String]
        public var retention: Retention
        public var sensitive: Bool?

        enum CodingKeys: String, CodingKey {
            case retention, sensitive
            case redactedFields = "redacted_fields"
        }

        public init(redactedFields: [String] = [], retention: Retention = .sessionOnly, sensitive: Bool? = nil) {
            self.redactedFields = redactedFields
            self.retention = retention
            self.sensitive = sensitive
        }
    }

    public var app: String
    public var bundleID: String?
    public var surface: Surface
    public var textBlock: TextBlock?
    public var uiContext: UIContext
    public var confidence: Double
    public var rationale: String?
    public var privacy: Privacy

    enum CodingKeys: String, CodingKey {
        case app, surface, confidence, rationale, privacy
        case bundleID = "bundle_id"
        case textBlock = "text_block"
        case uiContext = "ui_context"
    }

    public init(
        app: String,
        bundleID: String? = nil,
        surface: Surface,
        textBlock: TextBlock? = nil,
        uiContext: UIContext = UIContext(),
        confidence: Double = 0,
        rationale: String? = nil,
        privacy: Privacy = Privacy()
    ) {
        self.app = app
        self.bundleID = bundleID
        self.surface = surface
        self.textBlock = textBlock
        self.uiContext = uiContext
        self.confidence = min(1, max(0, confidence))
        self.rationale = rationale
        self.privacy = privacy
    }

    public var isSensitive: Bool { privacy.sensitive == true }

    /// Stable identity of "this context version", used for dismissal suppression.
    public var versionKey: String {
        let range = textBlock?.selection.map { "\($0)" } ?? "-"
        return "\(bundleID ?? app)|\(textBlock?.id ?? "-")|\(range)|\(textBlock?.text?.hashValue ?? 0)"
    }

    public func with(confidence: Double, rationale: String?) -> ContextObject {
        var copy = self
        copy.confidence = min(1, max(0, confidence))
        copy.rationale = rationale
        return copy
    }
}
