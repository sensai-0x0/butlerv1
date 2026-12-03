import ButlerCore
import Foundation

/// Answers the Supervisor's calls into Butler.app (S5). Only `host.model.generate` is served, and only for
/// `supervise.*` profiles: the evidence bundle goes to the runtime as untrusted data, with product memory context
/// off (the runtime enforces that too), no tools and no sensitive items. The Supervisor never sees a key; consent,
/// routing and output validation are the runtime's, exactly as for every other call. Butler caps the calls per day
/// itself (`SupervisorCallBudget`), whatever the Supervisor counts.
public struct SupervisorHostHandler: Sendable {
    public typealias ConnectionProvider = @Sendable () async throws -> RuntimeConnection
    public static let maxEvidenceBytes = 65_536
    static let profilePattern = try! NSRegularExpression(pattern: "^supervise\\.[a-z_]{1,32}$")

    private let connection: ConnectionProvider
    private let timeout: Duration
    private let budget: SupervisorCallBudget

    public init(connection: @escaping ConnectionProvider, timeout: Duration = .seconds(150),
                budget: SupervisorCallBudget = SupervisorCallBudget()) {
        self.connection = connection
        self.timeout = timeout
        self.budget = budget
    }

    public func handle(method: String, params: [String: JSONValue]) async -> Result<[String: JSONValue], SupervisorProtocolError> {
        guard method == "host.model.generate" else {
            return .failure(Self.error(.notAllowed, "\(method) is not served by this build"))
        }
        guard case .string(let profile)? = params["profile"],
              Self.profilePattern.firstMatch(in: profile, range: NSRange(profile.startIndex..., in: profile)) != nil,
              case .object(let evidence)? = params["evidence"], case .object(let schema)? = params["response_schema"],
              let bundle = try? SupervisorCanonical.encoder().encode(JSONValue.object(evidence)),
              bundle.count <= Self.maxEvidenceBytes
        else {
            return .failure(Self.error(.invalidRequest, "host.model.generate params are not valid"))
        }
        guard await budget.spend() else {
            return .failure(Self.error(.budgetExhausted, "today's Supervisor model calls are used up", retryable: true))
        }
        let request = RuntimeModelRequest(
            modelProfile: profile, messages: [.user(String(decoding: bundle, as: UTF8.self))], responseSchema: schema,
            maxOutputTokens: 4_000,
            metadata: RuntimeRequestMetadata(useContext: false, includeSensitive: false, supervision: RuntimeSupervisionLevel.none))
        do {
            let response = try await connection().generate(request, timeout: timeout)
            let model = response.model
            guard let output = response.structuredOutput, let tier = response.tier else {
                return .failure(Self.error(.internalError, "the model returned no structured output", retryable: true))
            }
            var result: [String: JSONValue] = [
                "output": .object(output), "model": .string(model), "model_tier": .string(tier),
                "input_tokens": .int(response.usage.inputTokens), "output_tokens": .int(response.usage.outputTokens),
            ]
            if let bundleVersion = response.bundleVersion { result["bundle_version"] = .string(bundleVersion) }
            return .success(result)
        } catch {
            return .failure(Self.error(.notAllowed, "the model call was not made or did not finish", retryable: true))
        }
    }

    static func error(_ code: SupervisorProtocolError.Code, _ message: String, retryable: Bool = false) -> SupervisorProtocolError {
        SupervisorProtocolError(code: code, message: message, retryable: retryable)
    }
}

/// Lets a refusal travel in a `Result`.
extension SupervisorProtocolError: Error {}
