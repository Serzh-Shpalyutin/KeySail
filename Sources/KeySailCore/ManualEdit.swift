/// UTF-16 offsets match the native Accessibility text-range API without tying Core to it.
public struct TextSpan: Equatable, Sendable {
    public let location: Int
    public let length: Int

    public init(location: Int, length: Int) {
        self.location = location
        self.length = length
    }
}

public struct ManualEdit: Equatable, Sendable {
    public let span: TextSpan
    public let original: String
    public let replacement: String
    public let target: InputLanguage

    public var replacementSpan: TextSpan {
        .init(location: span.location, length: replacement.utf16.count)
    }
}

/// Pure manual planner. Whole selected text/last token must use one supported
/// script; if uncertain we refuse rather than transform unrelated characters.
public struct ManualEditPlanner: Sendable {
    public static let maxSelection = 256
    public static let lookBehind = 128
    private let converter = LayoutConverter()

    public init() {}

    public func selected(_ text: String, span: TextSpan) -> ManualEdit? {
        guard span.location >= 0, span.length == text.utf16.count,
              span.length > 0, span.length <= Self.maxSelection else { return nil }
        return makeEdit(text, span: span)
    }

    /// The caller reads only a limited suffix preceding an empty selection.
    /// If that suffix is truncated, require a word boundary before the token.
    public func preceding(_ suffix: String, start: Int, cursor: Int) -> ManualEdit? {
        guard start >= 0, cursor >= start,
              suffix.utf16.count == cursor - start,
              suffix.utf16.count <= Self.lookBehind else { return nil }
        let withoutTrailing = suffix.drop(whileBack: { $0.isWhitespace })
        guard let last = withoutTrailing.split(whereSeparator: \.isWhitespace).last else { return nil }
        let tokenLength = last.utf16.count
        let trailingLength = suffix.utf16.count - withoutTrailing.utf16.count
        let tokenStart = cursor - trailingLength - tokenLength
        guard tokenStart > start || start == 0 else { return nil }
        return makeEdit(String(last), span: .init(location: tokenStart, length: tokenLength))
    }

    private func makeEdit(_ text: String, span: TextSpan) -> ManualEdit? {
        let words = text.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty, text.contains(where: \.isLetter) else { return nil }
        for source in InputLanguage.allCases {
            var result = ""
            var supported = true
            for character in text {
                if character.isWhitespace { result.append(character) }
                else if let replacement = converter.convert(String(character), from: source) { result += replacement }
                else { supported = false; break }
            }
            if supported, result != text {
                return .init(span: span, original: text, replacement: result, target: source.opposite)
            }
        }
        return nil
    }
}

private extension String {
    func drop(whileBack predicate: (Character) -> Bool) -> SubSequence {
        var end = endIndex
        while end > startIndex {
            let previous = index(before: end)
            guard predicate(self[previous]) else { break }
            end = previous
        }
        return self[..<end]
    }
}
