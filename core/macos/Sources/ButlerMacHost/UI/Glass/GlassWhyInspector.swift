import ButlerCore
import SwiftUI

/// "Why this suggestion": the reason in one sentence, the evidence as dots (filled: you went there
/// next; open: you went somewhere else), and the numbers Butler needed before it spoke.
struct GlassWhyInspector: View {
    let services: GlassServices
    @ObservedObject var state: GlassPanelState
    @ObservedObject var console: ButlerConsoleViewModel

    init(services: GlassServices) {
        self.services = services
        state = services.state
        console = services.console
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Why this suggestion").font(Glass.heading).foregroundStyle(Glass.ink)
                Spacer()
                Button { state.setInspector(false) } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Glass.ink2)
                        .frame(width: 24, height: 24).glassHover(radius: 6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close why")
            }
            if let candidate = console.activeCandidate {
                evidence(candidate.evidence)
                Spacer(minLength: 0)
                // Butler can't yet stop one suggestion for good, so this says exactly what it does.
                Button("Not now") {
                    services.onDismissCandidate()
                    state.showToast("Okay. Nothing more for this save.")
                }
                .glassButton(.ghost)
            } else {
                Text("There’s no suggestion right now.").font(Glass.body).foregroundStyle(Glass.ink2)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(width: DesignTokens.Size.glassInspectorWidth, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Why this suggestion")
    }

    @ViewBuilder private func evidence(_ evidence: CandidateEvidence) -> some View {
        Text(evidence.reason).font(Glass.body).foregroundStyle(Glass.ink).lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
        if let support = evidence.support, let sample = evidence.sampleSize, sample > 0 {
            EvidenceDots(filled: min(support, sample), total: min(sample, 12))
            VStack(spacing: 0) {
                stat("Went there next", "\(support) of \(sample)")
                stat("Share", "\(Int((Double(support) / Double(sample) * 100).rounded()))%")
            }
        } else {
            Text(builtInNote(evidence)).font(Glass.status).foregroundStyle(Glass.ink2).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        Text("Learned on this Mac from what you opened next. Butler never reads what’s inside your files.")
            .font(Glass.status).foregroundStyle(Glass.ink2).lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func builtInNote(_ evidence: CandidateEvidence) -> String {
        if let layout = evidence.layout {
            return "Butler found exactly one match using the \(layout) layout. One match, it offers it. None or two, it stays quiet."
        }
        return "A built-in rule. It needs no history."
    }

    private func stat(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(Glass.ink2)
            Spacer()
            Text(value).fontWeight(.medium).monospacedDigit().foregroundStyle(Glass.ink)
        }
        .font(Glass.body)
        .padding(.vertical, 6)
        .overlay(alignment: .top) { Rectangle().fill(Glass.line).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }
}

/// Filled dots are the times you went to the suggested place next; open dots are other moves.
/// They fill one after another when the inspector opens.
struct EvidenceDots: View {
    let filled: Int
    let total: Int
    @State private var shown = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.glassSnapshot) private var snapshot

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<total, id: \.self) { index in
                Circle()
                    .strokeBorder(index < filled ? Glass.enso : Glass.idle, lineWidth: 1.5)
                    .background(Circle().fill(index < filled && index < shown ? Glass.enso : .clear))
                    .frame(width: 12, height: 12)
                    .scaleEffect(index < shown ? 1 : 0.6)
                    .opacity(index < shown ? 1 : 0.3)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement()
        .accessibilityLabel("\(filled) of your last \(total) moves")
        .onAppear { if reduceMotion || snapshot { shown = total } }
        .task {
            if reduceMotion || snapshot { return }
            for step in 1...max(total, 1) {
                try? await Task.sleep(for: .milliseconds(70))
                withAnimation(Glass.pop(false)) { shown = step }
            }
        }
    }
}
