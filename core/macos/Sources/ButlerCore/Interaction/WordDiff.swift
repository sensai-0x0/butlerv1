import Foundation

public enum DiffSegment: Equatable, Sendable {
    case same(String)
    case removed(String)
    case added(String)
}

/// Word-level diff for before/after previews (task-uiux 8.1).
/// LCS over whitespace-delimited tokens; whitespace is kept attached to each word.
public enum WordDiff {
    /// Beyond this many tokens per side, fall back to a whole-text replace to bound cost.
    public static let maxTokens = 1_500

    public static func diff(_ before: String, _ after: String) -> [DiffSegment] {
        let a = tokens(before)
        let b = tokens(after)
        if a == b { return before.isEmpty ? [] : [.same(before)] }
        guard a.count <= maxTokens, b.count <= maxTokens else {
            return [.removed(before), .added(after)].filter { !$0.isEmpty }
        }
        return merge(walk(a, b, lcsTable(a, b)))
    }

    /// "Removed: … Added: …" phrasing for VoiceOver.
    public static func spokenSummary(_ segments: [DiffSegment]) -> String {
        segments.compactMap { segment -> String? in
            switch segment {
            case .same: return nil
            case let .removed(text): return "\(ButlerCopy.diffRemoved): \(text.trimmingCharacters(in: .whitespaces))"
            case let .added(text): return "\(ButlerCopy.diffAdded): \(text.trimmingCharacters(in: .whitespaces))"
            }
        }.joined(separator: ". ")
    }

    /// Splits into tokens of "word + trailing whitespace", so rejoining tokens restores the text.
    static func tokens(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        var sawSpace = false
        for ch in text {
            if !ch.isWhitespace, sawSpace {
                result.append(current)
                current = ""
                sawSpace = false
            }
            if ch.isWhitespace { sawSpace = true }
            current.append(ch)
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private static func lcsTable(_ a: [String], _ b: [String]) -> [[Int]] {
        var table = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                table[i][j] = a[i] == b[j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
            }
        }
        return table
    }

    private static func walk(_ a: [String], _ b: [String], _ t: [[Int]]) -> [DiffSegment] {
        var out: [DiffSegment] = []
        var i = 0, j = 0
        while i < a.count, j < b.count {
            if a[i] == b[j] {
                out.append(.same(a[i])); i += 1; j += 1
            } else if t[i + 1][j] >= t[i][j + 1] {
                out.append(.removed(a[i])); i += 1
            } else {
                out.append(.added(b[j])); j += 1
            }
        }
        out += a[i...].map { .removed($0) }
        out += b[j...].map { .added($0) }
        return out
    }

    private static func merge(_ segments: [DiffSegment]) -> [DiffSegment] {
        segments.reduce(into: [DiffSegment]()) { acc, seg in
            switch (acc.last, seg) {
            case let (.same(x)?, .same(y)): acc[acc.count - 1] = .same(x + y)
            case let (.removed(x)?, .removed(y)): acc[acc.count - 1] = .removed(x + y)
            case let (.added(x)?, .added(y)): acc[acc.count - 1] = .added(x + y)
            default: acc.append(seg)
            }
        }
    }
}

private extension DiffSegment {
    var isEmpty: Bool {
        switch self {
        case let .same(s), let .removed(s), let .added(s): return s.isEmpty
        }
    }
}
