import ButlerCore
import ButlerIntelligenceHost
import SwiftUI

/// Proposed lessons waiting for the person (ADR-0008). The text is shown exactly as it would be stored.
/// Remember, Edit (then Save and remember) and Not this one; remembered lessons can be forgotten.
struct LessonsSection: View {
    @ObservedObject var center: LessonCenter
    @State private var editing: String?
    @State private var draft = ""
    @State private var editFailed = false

    static func kindLabel(_ kind: RuntimeLessonKind) -> String {
        switch kind {
        case .lesson: ButlerCopy.lessonsKindLesson
        case .decision: ButlerCopy.lessonsKindDecision
        case .fact: ButlerCopy.lessonsKindFact
        }
    }

    var body: some View {
        if !center.proposals.isEmpty {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
                Text(ButlerCopy.lessonsHeading).font(ButlerStyle.body.weight(.semibold))
                Text(ButlerCopy.lessonsNote).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(center.proposals) { proposal in row(proposal) }
            }
            .accessibilityElement(children: .contain)
        }
    }

    @ViewBuilder private func row(_ proposal: LessonCenter.Proposal) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
            Text(Self.kindLabel(proposal.kind)).font(ButlerStyle.caption.weight(.semibold))
            if editing == proposal.id {
                TextField(ButlerCopy.lessonsEdit, text: $draft, axis: .vertical)
                    .textFieldStyle(.roundedBorder).font(ButlerStyle.caption).lineLimit(1...4)
                if editFailed {
                    Text(ButlerCopy.lessonsEditFailed).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.danger)
                }
            } else {
                Text(proposal.text).font(ButlerStyle.caption).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: DesignTokens.Spacing.s2) {
                if editing == proposal.id {
                    ButlerAsyncButton(title: ButlerCopy.lessonsSave, systemName: "checkmark", variant: .primary) {
                        editFailed = !(await center.approve(proposal.id, editedText: draft))
                        if !editFailed { editing = nil }
                    }
                } else {
                    ButlerAsyncButton(title: ButlerCopy.lessonsApprove, systemName: "checkmark", variant: .primary) {
                        await center.approve(proposal.id)
                    }
                    Button(ButlerCopy.lessonsEdit) {
                        draft = proposal.text
                        editFailed = false
                        editing = proposal.id
                    }.butlerButton(.ghost)
                }
                ButlerAsyncButton(title: ButlerCopy.lessonsDecline, systemName: "xmark", variant: .ghost) {
                    await center.decline(proposal.id)
                }
            }
        }
    }
}
