import Foundation

/// One bounded value assignment for a query or a verified plain control.
/// Never request a nonempty selection or fall back to a second write.
public enum SearchTransaction {
    public static let limit = 80
    public static let wordLimit = 20

    private static func word(_ value: String) -> Bool {
        guard (1...wordLimit).contains(value.utf16.count) else { return false }
        let english = value.contains(where: \.isLetter) &&
            value.first?.isLetter == true && value.last?.isLetter == true &&
            value.unicodeScalars.allSatisfy {
                (65...90).contains($0.value) || (97...122).contains($0.value) || $0 == ";" || $0 == "'"
            }
        return english || value.unicodeScalars.allSatisfy {
            (1040...1103).contains($0.value) || $0 == "ё" || $0 == "Ё"
        }
    }

    public static func accepts(_ value: String) -> Bool {
        guard (2...limit).contains(value.utf16.count) else { return false }
        let normalized = value.replacingOccurrences(of: "\u{a0}", with: " ")
        let phrase = normalized.last == " " ? String(normalized.dropLast()) : normalized
        return !phrase.isEmpty && phrase.components(separatedBy: " ").allSatisfy(word)
    }

    public enum Field: Sendable { case search, plain }

    /// Keep the non-search path within the existing planning window. Reject
    /// markup, object replacements, line breaks, URL/credential punctuation
    /// and digits. No value assignment in a structured editor.
    private static func plain(_ value: String) -> Bool {
        (1...ManualEditPlanner.lookBehind).contains(value.utf16.count) &&
        value.unicodeScalars.allSatisfy {
            (65...90).contains($0.value) || (97...122).contains($0.value) ||
            (1040...1103).contains($0.value) || $0 == "ё" || $0 == "Ё" ||
            " \u{a0}.,!?;:’'…«»“”()-".unicodeScalars.contains($0)
        }
    }

    public static func run(original: String, replacement: String, caret: TextSpan, editSpan: TextSpan? = nil,
                           field: Field = .search, repairStartReset: Bool = false,
                           focused: () -> Bool, count: () -> Int?, selection: () -> TextSpan?,
                           text: (TextSpan) -> String?, write: (String) -> Void,
                           collapse: (TextSpan) -> Void, settle: (Int) -> Bool) -> SelectionTransaction.Outcome {
        let length = original.utf16.count
        let edit = editSpan ?? TextSpan(location: 0, length: length)
        let valid = field == .search ? accepts : plain
        let maximum = field == .search ? limit : ManualEditPlanner.lookBehind
        guard original != replacement, !replacement.isEmpty, length > 0, caret.length == 0,
              (1...maximum).contains(caret.location), edit.location >= 0,
              edit.length == length, edit.location <= caret.location - length,
              focused(), count() == caret.location, selection() == caret else { return .unchanged }
        let span = TextSpan(location: 0, length: caret.location)
        guard let before = text(span), before.utf16.count == span.length, valid(before),
              (before as NSString).substring(with: NSRange(location: edit.location, length: edit.length)) == original
        else { return .unchanged }
        let prefix = (before as NSString).substring(to: edit.location)
        let tail = (before as NSString).substring(from: edit.location + edit.length)
        if field == .search {
            guard accepts(original), accepts(replacement), original.last?.isWhitespace == false,
                  replacement.last?.isWhitespace == false,
                  prefix.isEmpty || prefix.last == " " || prefix.last == "\u{a0}",
                  tail.isEmpty || tail == " " || tail == "\u{a0}" else { return .unchanged }
        }
        let after = prefix + replacement + tail
        guard valid(after) else { return .unchanged }
        let result = TextSpan(location: 0, length: after.utf16.count)
        let end = TextSpan(location: result.length, length: 0)
        guard focused(), selection() == caret, text(span) == before,
              count() == caret.location else { return .unchanged }
        write(after)
        var repairs = 0
        for delay in [0, 3, 6, 12, 18, 24] {
            if delay > 0 && !settle(delay) { break }
            guard focused() else { return .unconfirmed }
            guard let size = count(), let observed = selection() else { continue }
            guard size == result.length || size == span.length else { return .unconfirmed }
            guard size == result.length, let current = text(result) else { continue }
            if current == before && observed == caret { continue }
            guard current == after else { return .unconfirmed }
            var toRepair = observed
            if observed == end {
                // A renderer or a controlled field can echo a value and then
                // discard it on its next frame. Confirm text AND caret again.
                guard settle(20), focused(), count() == result.length, text(result) == after,
                      let stable = selection() else { return .unconfirmed }
                if stable == end { return .applied }
                toRepair = stable
            }
            let beforeSpace = after.last?.isWhitespace == true &&
                toRepair == TextSpan(location: end.location - 1, length: 0)
            // Some web search inputs reset a collapsed caret to offset
            // zero after AXValue changes, including on the next renderer
            // frame. Repair only that exact reset, only when this route
            // opted in, and only over the already-confirmed new text.
            let resetToStart = field == .search && repairStartReset &&
                toRepair == TextSpan(location: 0, length: 0)
            guard (toRepair == result || beforeSpace || resetToStart), repairs < 2, focused(),
                  count() == result.length, text(result) == after, selection() == toRepair
            else { return .unconfirmed }
            collapse(end)
            repairs += 1
        }
        return .unconfirmed
    }
}
