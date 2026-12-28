/// Explicit case conversion preserves punctuation, whitespace, and uncased
/// characters. Mixed case becomes uppercase; all uppercase becomes lowercase.
public struct CaseEditPlanner: Sendable {
    public static let maxSource = 2_000
    public static let maxResult = 4_000

    public init() {}

    public func selected(_ text: String, span: TextSpan, layout: InputLanguage) -> ManualEdit? {
        guard span.location >= 0, span.length == text.utf16.count,
              (1...Self.maxSource).contains(span.length) else { return nil }
        let upper = text.uppercased()
        let lower = text.lowercased()
        guard upper != lower else { return nil }
        let replacement = text == upper ? lower : upper
        guard replacement != text, (1...Self.maxResult).contains(replacement.utf16.count) else { return nil }
        return ManualEdit(span: span, original: text, replacement: replacement, target: layout)
    }
}
