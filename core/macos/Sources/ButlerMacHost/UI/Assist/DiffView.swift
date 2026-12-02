import ButlerCore
import SwiftUI

/// Word-level before/after preview (task-uiux 8.1). Deletions are struck through and
/// insertions underlined, so colour is never the only signal.
struct DiffView: View {
    let segments: [DiffSegment]
    var collapsedLines = 6

    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
            Text(attributed)
                .font(ButlerStyle.body)
                .lineLimit(expanded ? nil : collapsedLines)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(WordDiff.spokenSummary(segments))
            if !expanded, lineEstimate > collapsedLines {
                Button(ButlerCopy.diffShowFull) { expanded = true }
                    .buttonStyle(.link)
                    .font(ButlerStyle.caption)
            }
        }
    }

    private var lineEstimate: Int {
        let characters = segments.reduce(0) { total, seg in
            switch seg {
            case let .same(t), let .removed(t), let .added(t): return total + t.count
            }
        }
        return characters / 48 + 1
    }

    private var attributed: AttributedString {
        segments.reduce(into: AttributedString()) { result, segment in
            switch segment {
            case let .same(text):
                var part = AttributedString(text)
                part.foregroundColor = ButlerStyle.textPrimary
                result += part
            case let .removed(text):
                var part = AttributedString(text)
                part.strikethroughStyle = .single
                part.foregroundColor = ButlerStyle.danger
                result += part
            case let .added(text):
                var part = AttributedString(text)
                part.underlineStyle = .single
                part.foregroundColor = ButlerStyle.success
                result += part
            }
        }
    }
}
