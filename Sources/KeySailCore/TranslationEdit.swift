import Foundation

/// Deliberate selected-text translation. The engine is platform independent;
/// the macOS adapter supplies a locally generated translation.
public struct TranslationEditPlanner: Sendable {
    public static let maxSource = 2_000
    public static let maxResult = 4_000
    public init() {}

    public func sourceLanguage(_ text: String) -> InputLanguage? {
        guard (1...Self.maxSource).contains(text.utf16.count) else { return nil }
        var en = 0, ru = 0
        for scalar in text.lowercased().unicodeScalars {
            if (97...122).contains(scalar.value) { en += 1 }
            else if (1072...1103).contains(scalar.value) || scalar.value == 1105 { ru += 1 }
            else if CharacterSet.letters.contains(scalar) { return nil }
        }
        // Mixed prose with a few foreign names is allowed; equally mixed
        // or unsupported languages are left untouched rather than guessed.
        if en >= 2 && en >= 3 * ru { return .english }
        if ru >= 2 && ru >= 3 * en { return .russian }
        return nil
    }

    public func edit(original: String, translated: String, span: TextSpan, source: InputLanguage) -> ManualEdit? {
        guard span.location >= 0, span.length == original.utf16.count,
              sourceLanguage(original) == source,
              (1...Self.maxResult).contains(translated.utf16.count),
              !translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              translated != original else { return nil }
        return ManualEdit(span: span, original: original, replacement: translated, target: source.opposite)
    }
}
