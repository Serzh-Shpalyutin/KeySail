/// Physical letter-key pairs shared by Apple Russian and RussianWin.
/// Ё uses different physical keys in these layouts and is deliberately omitted
/// until the selected layout variant can be passed explicitly.
public enum InputLanguage: String, CaseIterable, Sendable {
    case english, russian

    public var opposite: Self { self == .english ? .russian : .english }
}

public struct LayoutConverter: Sendable {
    private static let latin = Array("qwertyuiopasdfghjklzxcvbnm[];',.")
    private static let cyrillic = Array("йцукенгшщзфывапролдячсмитьхъжэбю")
    private static let upperLatin = Array("QWERTYUIOPASDFGHJKLZXCVBNM{}:\"<>")
    private static let upperCyrillic = Array("ЙЦУКЕНГШЩЗФЫВАПРОЛДЯЧСМИТЬХЪЖЭБЮ")
    private static let enToRu = Dictionary(uniqueKeysWithValues:
        Array(zip(latin, cyrillic)) + Array(zip(upperLatin, upperCyrillic)))
    private static let ruToEn = Dictionary(uniqueKeysWithValues:
        Array(zip(cyrillic, latin)) + Array(zip(upperCyrillic, upperLatin)))

    public init() {}

    /// Returns nil for unsupported characters instead of silently corrupting text.
    public func convert(_ word: String, from source: InputLanguage) -> String? {
        guard !word.isEmpty else { return nil }
        let map = source == .english ? Self.enToRu : Self.ruToEn
        var output = ""
        for character in word {
            guard let translated = map[character] else { return nil }
            output.append(translated)
        }
        return output
    }
}
