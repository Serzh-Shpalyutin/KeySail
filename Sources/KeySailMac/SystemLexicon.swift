import AppKit
import KeySailCore

/// NSSpellChecker is a macOS adapter, not part of the portable engine.
public struct SystemLexicon: SpellingLexicon {
    public init() {}

    public func status(of word: String, in language: InputLanguage) -> WordStatus {
        // AppKit spellchecking is performed on the main thread.
        guard Thread.isMainThread else { return .unavailable }
        return MainActor.assumeIsolated {
            let checker = NSSpellChecker.shared
            guard let identifier = Self.identifier(language, checker: checker) else { return .unavailable }
            let result = checker.checkSpelling(
                of: word, startingAt: 0, language: identifier, wrap: false,
                inSpellDocumentWithTag: 0, wordCount: nil
            )
            return result.location == NSNotFound ? .known : .unknown
        }
    }

    @MainActor
    private static func identifier(_ language: InputLanguage, checker: NSSpellChecker) -> String? {
        let prefix = language == .english ? "en" : "ru"
        return checker.availableLanguages.first { $0 == prefix || $0.hasPrefix(prefix + "_") || $0.hasPrefix(prefix + "-") }
    }

    public func correction(for word: String, in language: InputLanguage) -> String? {
        guard Thread.isMainThread else { return nil }
        return MainActor.assumeIsolated {
            let checker = NSSpellChecker.shared
            guard let identifier = Self.identifier(language, checker: checker) else { return nil }
            return checker.correction(forWordRange: NSRange(location: 0, length: word.utf16.count),
                                      in: word, language: identifier, inSpellDocumentWithTag: 0)
        }
    }

    public func suggestions(for word: String, in language: InputLanguage) -> [String] {
        guard Thread.isMainThread else { return [] }
        return MainActor.assumeIsolated {
            let checker = NSSpellChecker.shared
            guard let identifier = Self.identifier(language, checker: checker) else { return [] }
            return checker.guesses(forWordRange: NSRange(location: 0, length: word.utf16.count),
                                   in: word, language: identifier, inSpellDocumentWithTag: 0) ?? []
        }
    }
}
