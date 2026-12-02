import ButlerCore
import SwiftUI

/// Recordings received from Chrome over `workflow_draft`. Shown read-only: steps are
/// structural (site, path pattern, control kind), so they cannot be replayed.
struct ChromeDraftsSection: View {
    @ObservedObject var library: RoutineLibrary
    @State private var expandedID: String?

    var body: some View {
        if !library.chromeDrafts.isEmpty {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
                Text(ButlerCopy.chromeDraftsTitle).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                ForEach(library.chromeDrafts) { draft in
                    DisclosureGroup(isExpanded: Binding(
                        get: { expandedID == draft.draftId },
                        set: { expandedID = $0 ? draft.draftId : nil }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(draft.steps.enumerated()), id: \.offset) { index, step in
                                Text("\(index + 1). \(Self.label(step))").font(ButlerStyle.caption).lineLimit(1)
                            }
                            Text(ButlerCopy.chromeDraftsNote).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Button(ButlerCopy.chromeDraftsDelete, role: .destructive) {
                                Task { await library.deleteChromeDraft(draft) }
                            }
                        }
                        .padding(.top, 2)
                    } label: {
                        HStack {
                            Text(draft.name).font(ButlerStyle.body)
                            Spacer()
                            Text(ButlerCopy.chromeDraftsSteps(count: "\(draft.steps.count)"))
                                .font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                        }
                    }
                }
            }
        }
    }

    static func label(_ step: BrowserStep) -> String {
        let place = step.path.map { "\(step.site) \($0)" } ?? step.site
        switch step.kind {
        case .visit: return "Opened \(place)"
        case .click: return "Clicked a \(step.target ?? "control") on \(step.site)"
        case .switchTab: return "Switched to \(place)"
        case .switchWindow: return "Changed window to \(place)"
        }
    }
}
