import Foundation

/// Keyboard selection is independent of AXSelectedText's setter. It is
/// permitted only on a verified editable field and an exact short suffix.
/// No text is changed until the actual selection and surrounding text agree.
public enum VerifiedKeyboardSuffix {
    public enum Stage: String, Sendable {
        case initial, text, selecting, selectionRejected, writing, writeRejected, confirmed
    }
    private static func normalized(_ value: String) -> String {
        value.replacingOccurrences(of: "\u{00a0}", with: " ")
    }
    /// A remote renderer may publish each Shift+Left selection separately.
    /// Intermediate selections belong to the one suffix we requested.
    private static func ownedSelection(_ selected: TextSpan, suffix: TextSpan, caret: TextSpan) -> Bool {
        selected.location >= suffix.location && selected.location <= caret.location &&
            selected.length == caret.location - selected.location
    }

    private static let physicalKeys = "[]{}\"<>"

    /// Permit newly supported punctuation only when it is demonstrably an
    /// English-layout physical letter key in a recognized edit. The proof
    /// is the exact RU mapping (case may be folded by capitalization);
    /// keep the same already-entered prose delimiter if present. No general
    /// bracketed expressions, URLs, markup, or arbitrary punctuation edits.
    private static func physicalKeyEvidence(old: String, new: String) -> Bool {
        let hasExtra = { (value: String) in value.contains { physicalKeys.contains($0) } }
        guard hasExtra(old) || hasExtra(new) else { return true }
        let before = old.split(whereSeparator: \.isWhitespace).map(String.init)
        let after = new.split(whereSeparator: \.isWhitespace).map(String.init)
        guard before.count == after.count else { return false }
        return zip(before, after).allSatisfy { a, b in
            guard hasExtra(a) || hasExtra(b) else { return true }
            var source = a, target = b
            for _ in 0...4 {
                if hasExtra(source), !hasExtra(target), !target.isEmpty,
                   target.unicodeScalars.allSatisfy({ (1040...1103).contains($0.value) || $0 == "ё" || $0 == "Ё" }),
                   LayoutConverter().convert(source, from: .english)?.lowercased() == target.lowercased() { return true }
                guard let last = source.last, target.last == last, ".,!?;:\"".contains(last) else { return false }
                source.removeLast(); target.removeLast()
            }
            return false
        }
    }

    public static func eligible(old: String, new: String, span: TextSpan, caret: TextSpan) -> Bool {
        func valid(_ value: String) -> Bool {
            (1...40).contains(value.utf16.count) && value.contains(where: \.isLetter) &&
            value.unicodeScalars.allSatisfy {
                (65...90).contains($0.value) || (97...122).contains($0.value) ||
                (1040...1103).contains($0.value) || $0 == "ё" || $0 == "Ё" ||
                (" \u{00a0}.,!?;:'-" + physicalKeys).unicodeScalars.contains($0)
            }
        }
        return old != new && valid(old) && valid(new) && physicalKeyEvidence(old: old, new: new) && span.location >= 0 &&
            span.length == old.utf16.count && caret.length == 0 &&
            span.location <= caret.location && caret.location - span.location == span.length
    }

    public static func run(old: String, new: String, span: TextSpan, caret: TextSpan,
                           focused: () -> Bool, count: () -> Int?, selection: () -> TextSpan?,
                           read: (TextSpan) -> String?, select: () -> Bool, replace: () -> Bool,
                           collapse: () -> Bool, settle: (Int) -> Bool, trace: (Stage) -> Void = { _ in }) -> SelectionTransaction.Outcome {
        trace(.initial)
        guard eligible(old: old, new: new, span: span, caret: caret), focused(),
              count() == caret.location, selection() == caret else { return .unsupported }
        trace(.text)
        let leftLength = min(8, span.location)
        let origin = span.location - leftLength
        let before = TextSpan(location: origin, length: leftLength + span.length)
        guard let fragment = read(before), fragment.utf16.count == before.length,
              normalized(fragment).hasSuffix(normalized(old)) else { return .unchanged }
        let prefix = String(fragment.dropLast(old.count))
        let afterText = prefix + new
        let after = TextSpan(location: origin, length: afterText.utf16.count)
        let end = TextSpan(location: origin + after.length, length: 0)
        func originalIntact() -> Bool { focused() && count() == caret.location && read(before).map(normalized) == normalized(fragment) }
        func repaired() -> Bool {
            guard originalIntact() else { return false }
            if selection() == caret { return true }
            guard let selected = selection(), selected.length > 0,
                  ownedSelection(selected, suffix: span, caret: caret), collapse() else { return false }
            return settle(8) && originalIntact() && selection() == caret
        }
        trace(.selecting)
        guard originalIntact(), selection() == caret, select() else { return .unchanged }
        var ready = false
        for delay in [2, 4, 8, 12, 16, 20, 25, 30] {
            guard settle(delay), originalIntact() else { break }
            guard let observed = selection() else { continue }
            if observed == span { ready = true; break }
            if !ownedSelection(observed, suffix: span, caret: caret) { break }
        }
        guard ready, settle(3), originalIntact(), selection() == span else {
            trace(.selectionRejected); _ = repaired(); return .unsupported
        }
        trace(.writing)
        // The adapter posts the replacement once, not a second fallback.
        guard replace() else { trace(.writeRejected); _ = repaired(); return .unsupported }
        for delay in [2, 4, 8, 12, 16, 20, 25, 30] {
            guard settle(delay), focused() else { return .unconfirmed }
            if count() == end.location, read(after).map(normalized) == normalized(afterText), selection() == end {
                guard settle(8), focused(), count() == end.location,
                      read(after).map(normalized) == normalized(afterText), selection() == end else { return .unconfirmed }
                trace(.confirmed); return .applied
            }
        }
        trace(.writeRejected)
        if originalIntact() { _ = repaired(); return .unsupported }
        return .unconfirmed
    }
}
