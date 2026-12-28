import Foundation

/// Only explicitly entered tokens; no captured text or personal dictionaries.
public struct UserDictionaryEntry: Codable, Equatable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case word, exception }
    public let text: String
    public let kind: Kind
    public var normalized: String { text.precomposedStringWithCanonicalMapping.lowercased() }
    public var id: String { kind.rawValue + ":" + normalized }
    public var language: InputLanguage? { Self.language(of: normalized) }

    public init?(_ raw: String, kind: Kind) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        guard (1...64).contains(text.count), text.contains(where: \.isLetter),
              !text.unicodeScalars.contains(where: {
                  CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0)
              }) else { return nil }
        if kind == .word && Self.language(of: text.lowercased()) == nil { return nil }
        self.text = text
        self.kind = kind
    }

    private static func language(of word: String) -> InputLanguage? {
        guard !word.isEmpty else { return nil }
        let scalars = word.unicodeScalars
        if scalars.allSatisfy({ (97...122).contains($0.value) }) { return .english }
        if scalars.allSatisfy({ (1072...1103).contains($0.value) || $0.value == 1105 }) { return .russian }
        return nil
    }
}

/// Snapshot rebuilt only when the user edits their dictionary.
public struct UserVocabulary: Sendable {
    public let exceptions: Set<String>
    private let words: [InputLanguage: Set<String>]

    public init(entries: [UserDictionaryEntry] = []) {
        var exceptions = Set<String>(), words: [InputLanguage: Set<String>] = [:]
        for entry in entries {
            if entry.kind == .exception { exceptions.insert(entry.normalized) }
            else if let language = entry.language { words[language, default: []].insert(entry.normalized) }
        }
        self.exceptions = exceptions
        self.words = words
    }

    public func contains(_ word: String, in language: InputLanguage) -> Bool {
        words[language]?.contains(word.lowercased()) == true
    }

    func spellingSuggestions(for word: String, in language: InputLanguage) -> [String] {
        (words[language] ?? []).filter { SpellingPlanner.oneEdit(word.lowercased(), $0) != nil }.sorted()
    }

    public func hasPrefix(_ prefix: String, in language: InputLanguage) -> Bool {
        let key = prefix.lowercased()
        return words[language]?.contains(where: { $0.hasPrefix(key) }) == true
    }
}

/// The ordinary system dictionary is not modified.
public struct UserLexicon<Base: Lexicon>: Lexicon {
    private let base: Base
    private let vocabulary: UserVocabulary
    public init(base: Base, vocabulary: UserVocabulary) {
        self.base = base
        self.vocabulary = vocabulary
    }
    public func status(of word: String, in language: InputLanguage) -> WordStatus {
        if isCustomWord(word, in: language) { return .known }
        return base.status(of: word, in: language)
    }
    public func isCustomWord(_ word: String, in language: InputLanguage) -> Bool {
        vocabulary.contains(word, in: language)
    }
    public func hasCustomPrefix(_ prefix: String, in language: InputLanguage) -> Bool {
        vocabulary.hasPrefix(prefix, in: language)
    }
}


extension UserLexicon: SpellingLexicon where Base: SpellingLexicon {
    public func correction(for word: String, in language: InputLanguage) -> String? {
        base.correction(for: word, in: language)
    }

    public func suggestions(for word: String, in language: InputLanguage) -> [String] {
        vocabulary.spellingSuggestions(for: word, in: language) + base.suggestions(for: word, in: language)
    }
}
