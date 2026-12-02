import Foundation

/// Conservative detector for text that must not leave the Mac by default or be kept as a lesson:
/// card/IBAN-like numbers, US SSNs, and words that signal credentials or identity documents.
public enum SensitiveText {
    static let patterns: [NSRegularExpression] = [
        #"\b(?:\d[ -]?){13,19}\b"#, #"\b[A-Z]{2}\d{2}[A-Z0-9]{11,30}\b"#, #"\b\d{3}-\d{2}-\d{4}\b"#,
        #"(?i)\b(password|passcode|passport|pin code|social security|tax file number|api[_ -]?key|secret key)\b"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    public static func contains(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..., in: text)
        return patterns.contains { $0.firstMatch(in: text, range: range) != nil }
    }
}
