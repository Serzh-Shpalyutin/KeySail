public enum WordStatus: Sendable, Equatable {
    case known, unknown, unavailable
}

/// An injected service; no platform dictionaries or network dependencies in Core.
public protocol Lexicon {
    func status(of word: String, in language: InputLanguage) -> WordStatus
    func isCustomWord(_ word: String, in language: InputLanguage) -> Bool
    func hasCustomPrefix(_ prefix: String, in language: InputLanguage) -> Bool
}

public extension Lexicon {
    func isCustomWord(_ word: String, in language: InputLanguage) -> Bool { false }
    func hasCustomPrefix(_ prefix: String, in language: InputLanguage) -> Bool { false }
}

public enum SkipReason: String, Sendable, Equatable {
    case unsupportedToken, tooShort, shortUncertain, acronym, mixedCase, excluded, sourceRecognized
    case targetUnrecognized, dictionaryUnavailable
}

public struct Correction: Sendable, Equatable {
    public let original: String
    public let replacement: String
    public let source: InputLanguage
    public var target: InputLanguage { source.opposite }
}

public enum CorrectionDecision: Sendable, Equatable {
    case keep(SkipReason)
    case replace(Correction)
}

/// Pure, precision-first suggestion. Never edits the foreground application itself.
public struct CorrectionEngine: Sendable {
    private let converter = LayoutConverter()
    public init() {}

    public func evaluate(
        _ word: String, source: InputLanguage, lexicon: some Lexicon,
        exclusions: Set<String> = []
    ) -> CorrectionDecision {
        guard word.count >= 2 else { return .keep(.tooShort) }
        guard word.count <= 64,
              let candidate = converter.convert(word, from: source) else {
            return .keep(.unsupportedToken)
        }
        guard !word.allSatisfy(\.isUppercase) else { return .keep(.acronym) }
        // Accept lowercase and ordinary title case only.
        guard word.dropFirst().allSatisfy(\.isLowercase) else { return .keep(.mixedCase) }
        let original = word.lowercased()
        let replacement = candidate.lowercased()
        guard !exclusions.contains(original), !exclusions.contains(replacement) else { return .keep(.excluded) }
        if word.count <= 3,
           !ShortWordPolicy.permits(original: original, replacement: replacement, target: source.opposite) {
            return .keep(.shortUncertain)
        }
        let originalStatus = lexicon.status(of: original, in: source)
        let candidateStatus = lexicon.status(of: replacement, in: source.opposite)
        guard originalStatus != .unavailable, candidateStatus != .unavailable else {
            return .keep(.dictionaryUnavailable)
        }
        guard originalStatus == .unknown else { return .keep(.sourceRecognized) }
        guard candidateStatus == .known else { return .keep(.targetUnrecognized) }
        return .replace(Correction(original: word, replacement: candidate, source: source))
    }
}
