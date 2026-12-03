import Foundation
import MetricKit
import os

/// Receives MetricKit diagnostics (crashes, hangs, CPU and disk-write exceptions) that macOS delivers to Butler
/// itself, usually on the next launch, and keeps them in `DiagnosticPayloadStore`. No network, no SDK, no prompt:
/// this is Apple's on-device channel (docs/observability.md, O1).
public final class MetricKitCollector: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    private static let log = Logger(subsystem: "com.metacogna.butler", category: "diagnostics")

    private let store: DiagnosticPayloadStore
    private var started = false

    public init(store: DiagnosticPayloadStore = DiagnosticPayloadStore()) {
        self.store = store
    }

    public func start() {
        guard !started else { return }
        started = true
        MXMetricManager.shared.add(self)
    }

    public func stop() {
        guard started else { return }
        started = false
        MXMetricManager.shared.remove(self)
    }

    public func didReceive(_ payloads: [MXDiagnosticPayload]) {
        var saved = 0
        for payload in payloads {
            do {
                try store.save(payload.jsonRepresentation())
                saved += 1
            } catch {
                Self.log.error("diagnostics.save_failed error_class=\(String(describing: type(of: error)), privacy: .public)")
            }
        }
        Self.log.notice("diagnostics.received payloads=\(payloads.count, privacy: .public) saved=\(saved, privacy: .public)")
    }
}
