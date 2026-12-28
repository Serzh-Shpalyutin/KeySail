import Foundation

/// Explicit, case-sensitive user rules, independent of the language model.
public struct TextSubstitutionRule: Codable, Equatable, Identifiable, Sendable {
    public let trigger: String
    public let replacement: String
    public var id: String { trigger }

    public init?(_ trigger: String, replacement: String) {
        guard (1...48).contains(trigger.utf16.count),
              !trigger.contains(where: \.isWhitespace),
              !trigger.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              (1...128).contains(replacement.utf16.count),
              !replacement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              replacement == replacement.trimmingCharacters(in: .whitespacesAndNewlines),
              !replacement.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              trigger != replacement else { return nil }
        self.trigger = trigger
        self.replacement = replacement
    }

    public static let examples = [
        TextSubstitutionRule("P-", replacement: "₽")!,
        TextSubstitutionRule("Р-", replacement: "₽")!,
        TextSubstitutionRule("->", replacement: "→")!
    ]
}

public struct TextSubstitutionPlanner: Sendable {
    private let rules: [String: TextSubstitutionRule]
    public init(rules: [TextSubstitutionRule] = []) {
        self.rules = Dictionary(rules.map { ($0.trigger, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Early layout correction must not consume a prefix of an explicit trigger.
    public func protectsPartial(_ suffix: String) -> Bool {
        guard let last = suffix.last, !last.isWhitespace,
              let token = suffix.split(whereSeparator: \.isWhitespace).last else { return false }
        return rules.keys.contains { $0.hasPrefix(token) }
    }

    public func matchingRule(_ suffix: String, start: Int, cursor: Int) -> TextSubstitutionRule? {
        guard start >= 0, cursor >= start, cursor - start == suffix.utf16.count,
              suffix.utf16.count <= ManualEditPlanner.lookBehind,
              suffix.last == " ", let last = suffix.dropLast().last, !last.isWhitespace,
              let token = suffix.dropLast().split(whereSeparator: \.isWhitespace).last,
              cursor - 1 - token.utf16.count > start || start == 0 else { return nil }
        return rules[String(token)]
    }

    public func completedWord(_ suffix: String, start: Int, cursor: Int,
                              source: InputLanguage, undone: TextSpan? = nil) -> ManualEdit? {
        guard let rule = matchingRule(suffix, start: start, cursor: cursor),
              let token = suffix.dropLast().split(whereSeparator: \.isWhitespace).last else { return nil }
        let span = TextSpan(location: cursor - 1 - token.utf16.count, length: token.utf16.count)
        if let undone, BoundaryTiming.overlapsUndo(span, undone: undone) { return nil }
        return ManualEdit(span: span, original: String(token), replacement: rule.replacement, target: source)
    }
}
