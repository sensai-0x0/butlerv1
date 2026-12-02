import ButlerCore
import ButlerIntelligenceHost
import SwiftUI

/// The reasoning card under an answer (ADR-0008): a quiet one-line cue, collapsed by default. Expanding it
/// shows what the answer rests on (grouped by memory tier), its assumptions, open questions and one next step.
/// It never takes focus, and "Ask this" fills the box without sending.
struct ReasoningCardView: View {
    let card: RuntimeReasoningCard
    let sources: [RuntimeSourceRef]
    let onReveal: (String) -> Void
    let onAsk: (String) -> Void
    @State private var expanded = false

    static func confidenceLabel(_ confidence: RuntimeConfidence) -> String {
        switch confidence {
        case .low: ButlerCopy.confidenceLow
        case .medium: ButlerCopy.confidenceMedium
        case .high: ButlerCopy.confidenceHigh
        }
    }

    static func tierLabel(_ tier: MemoryTier) -> String {
        switch tier {
        case .working: ButlerCopy.cardThisConversation
        case .episodic: ButlerCopy.memoryTierEpisodic
        case .semantic: ButlerCopy.memoryTierSemantic
        case .procedural: ButlerCopy.memoryTierProcedural
        }
    }

    /// Cited sources grouped by tier, in tier order; the working tier has no source to open.
    static func groups(_ card: RuntimeReasoningCard, sources: [RuntimeSourceRef]) -> [(MemoryTier, [Int])] {
        MemoryTier.allCases.compactMap { tier in
            let indices = card.basedOn.filter { $0.memoryTier == tier }.compactMap(\.sourceIndex)
                .filter { (1...sources.count).contains($0) }
            let mentioned = card.basedOn.contains { $0.memoryTier == tier }
            return mentioned ? (tier, indices) : nil
        }
    }

    var cue: String {
        let confidence = Self.confidenceLabel(card.confidence)
        let count = Set(card.basedOn.compactMap(\.sourceIndex)).count
        return count == 0 ? ButlerCopy.cardCueNoSources(confidence: confidence)
            : ButlerCopy.cardCue(confidence: confidence, count: String(count))
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
                basedOn
                list(ButlerCopy.cardAssumptions, card.assumptions)
                list(ButlerCopy.cardOpenQuestions, card.openQuestions, askable: true)
                if let next = card.nextStep {
                    labelled(ButlerCopy.cardNextStep) { Text(next).font(ButlerStyle.caption) }
                }
            }
            .padding(.top, DesignTokens.Spacing.s1)
        } label: {
            Text(cue).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
        }
        .accessibilityHint(ButlerCopy.cardExpand)
        .transaction { $0.animation = nil }  // no motion; respects Reduce Motion by not animating at all
    }

    @ViewBuilder private var basedOn: some View {
        let groups = Self.groups(card, sources: sources)
        if !groups.isEmpty {
            labelled(ButlerCopy.cardBasedOn) {
                ForEach(groups, id: \.0) { tier, indices in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Self.tierLabel(tier)).font(ButlerStyle.caption.weight(.semibold))
                        ForEach(indices, id: \.self) { index in
                            let source = sources[index - 1]
                            let title = source.title ?? source.sourceRef
                            Button("[\(index)] \(title)") { onReveal(source.sourceRef) }
                                .buttonStyle(.link)
                                .font(ButlerStyle.caption)
                                .accessibilityLabel(ButlerCopy.conversationSourceOpen(title: title))
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func list(_ title: String, _ items: [String], askable: Bool = false) -> some View {
        if !items.isEmpty {
            labelled(title) {
                ForEach(items, id: \.self) { item in
                    HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.s2) {
                        Text("• \(item)").font(ButlerStyle.caption).fixedSize(horizontal: false, vertical: true)
                        if askable {
                            Button(ButlerCopy.cardAskThis) { onAsk(item) }
                                .butlerButton(.ghost)
                                .help(ButlerCopy.cardAskThisHelp)
                        }
                    }
                }
            }
        }
    }

    private func labelled<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(ButlerStyle.caption.weight(.semibold)).foregroundStyle(ButlerStyle.textSecondary)
            content()
        }
    }
}
