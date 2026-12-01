import ButlerCore
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

public enum OnDeviceModelError: Error, Equatable {
    case unavailable
    case emptyResponse
}

/// Runs selection actions with Apple's on-device model, so nothing leaves the Mac
/// (Phase 1: "Local-only processing for selected text"). When the model is unavailable
/// Butler shows the Restricted state; it never falls back to a cloud model.
public struct OnDeviceModelClient: AssistModelPort {
    public init() {}

    public var privacy: PrivacyStatus { .localOnly }

    public func availability() async -> ModelAvailability {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return .available
            case let .unavailable(reason):
                return .unavailable(reason: String(describing: reason))
            }
        }
        #endif
        return .unavailable(reason: "requiresMacOS26")
    }

    public func run(_ action: AssistAction, text: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability else {
                throw OnDeviceModelError.unavailable
            }
            let session = LanguageModelSession(instructions: AssistPrompts.instructions)
            let response = try await session.respond(to: AssistPrompts.prompt(for: action, text: text))
            let cleaned = AssistPrompts.clean(response.content)
            guard !cleaned.isEmpty else { throw OnDeviceModelError.emptyResponse }
            return cleaned
        }
        #endif
        throw OnDeviceModelError.unavailable
    }
}
