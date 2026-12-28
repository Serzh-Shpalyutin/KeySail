/// A single, bounded text edit. The adapter verifies its foreground field
/// and exposes only selected-range and bounded range reads. Rich editors can
/// acknowledge a selection/write before their accessibility tree updates.
/// Recheck that exact range and text, never issue a second replacement.
public enum SelectionTransaction {
    public enum Outcome: Equatable, Sendable {
        case applied
        case unchanged
        case unsupported
        case unconfirmed
    }
    public enum Stage: Equatable, Sendable {
        case initialMismatch, selectionUnconfirmed, prewriteMismatch
        case writeRejectedRestored, writeUnconfirmed, caretUnconfirmed, applied
    }
    public struct BoundaryEdit: Equatable, Sendable {
        public let span: TextSpan
        public let original: String
        public let replacement: String
    }

    /// Keep a typed delimiter in the same edit, so the editor's native
    /// insertion caret ends AFTER the delimiter, not before it. This reads
    /// only the exact word and the bounded punctuation/space before the
    /// existing caret. Never absorb any following typed word or selection.
    public static func includingBoundary(
        span: TextSpan, original: String, replacement: String,
        caret: TextSpan, limit: Int, read: (TextSpan) -> String?
    ) -> BoundaryEdit? {
        guard span.location >= 0, span.length == original.utf16.count, span.length > 0,
              caret.length == 0, caret.location >= span.location,
              caret.location - span.location >= span.length else { return nil }
        let length = caret.location - span.location
        let tailLength = length - span.length
        guard (1...5).contains(tailLength), length <= limit,
              replacement.utf16.count <= limit - tailLength else { return nil }
        let full = TextSpan(location: span.location, length: length)
        guard let actual = read(full), actual.utf16.count == length,
              actual.hasPrefix(original) else { return nil }
        let tail = String(actual.dropFirst(original.count))
        guard tail.utf16.count == tailLength,
              let last = tail.last, last == " " || last == "\u{00a0}",
              tail.dropLast().allSatisfy({ ".,!?;:…)»”“".contains($0) || $0 == "\"" }) else { return nil }
        return BoundaryEdit(span: full, original: actual, replacement: replacement + tail)
    }

    private enum Observation { case ready, waiting, unsafe }

    public static func run(
        originalSelection: TextSpan,
        editSpan: TextSpan,
        original: String,
        replacement: String,
        finalSelection: TextSpan,
        focused: () -> Bool,
        sameApplication: () -> Bool,
        selection: () -> TextSpan?,
        text: (TextSpan) -> String?,
        select: (TextSpan) -> Bool,
        replace: (String) -> Bool,
        settle: ((Int) -> Bool)? = nil,
        trace: ((Stage) -> Void)? = nil,
        documentLength: Int? = nil,
        currentLength: () -> Int? = { nil },
        selectedText: () -> String? = { nil },
        mayHaveWritten: () -> Bool = { true }
    ) -> Outcome {
        if let documentLength {
            guard let settle, editSpan.location >= 0, editSpan.length > 0,
                  documentLength >= editSpan.length, editSpan.location <= documentLength - editSpan.length,
                  documentLength - editSpan.length <= Int.max - replacement.utf16.count,
                  focused(), currentLength() == documentLength, selection() == originalSelection,
                  settle(4), currentLength() == documentLength else {
                trace?(.initialMismatch); return .unchanged
            }
        }
        let expectedLength = documentLength.map { $0 - editSpan.length + replacement.utf16.count }
        guard editSpan.length == original.utf16.count, original != replacement,
              focused(), selection() == originalSelection, text(editSpan) == original else {
            trace?(.initialMismatch); return .unchanged
        }

        let replacementSpan = TextSpan(location: editSpan.location, length: replacement.utf16.count)
        let insertionCaret = TextSpan(location: replacementSpan.location + replacementSpan.length, length: 0)

        // Optional brief rechecks for editors backed by another process.
        // No key events are generated and no operation is retried blindly.
        func confirmed(_ observe: () -> Observation) -> Bool {
            for delay in [0, 2, 4, 8, 12] {
                if delay > 0 {
                    guard let settle, settle(delay) else { return false }
                }
                switch observe() {
                case .ready: return true
                case .unsafe: return false
                case .waiting: continue
                }
            }
            return false
        }

        // Never move a caret or selection the user has independently changed.
        // On a delayed selection timeout, queue a restoration even if the
        // old range is still visible, so the pending select cannot win later.
        func restore(_ desired: TextSpan, from owned: [TextSpan], in span: TextSpan,
                     matching expected: String, force: Bool = false) -> Bool {
            var alreadyThere = false
            var unsafe = false
            func observe(allowOwned: Bool) -> Observation {
                guard sameApplication() else { unsafe = true; return .unsafe }
                guard let current = selection(), let content = text(span) else { return .waiting }
                guard content == expected, current == desired || owned.contains(current) else {
                    unsafe = true
                    return .unsafe
                }
                alreadyThere = current == desired
                return alreadyThere || allowOwned ? .ready : .waiting
            }
            guard confirmed({ observe(allowOwned: true) }) else { return false }
            if alreadyThere && !force { return true }
            _ = select(desired)
            if confirmed({ observe(allowOwned: false) }) { return true }
            // Some editors acknowledge the caret request but leave our
            // owned selection or insertion caret in its earlier position.
            // Retry only that exact caret, never the text write.
            guard !unsafe, originalSelection.length == 0, desired.length == 0,
                  focused(), text(span) == expected, let current = selection(),
                  current != desired, owned.contains(current) else { return false }
            _ = select(desired)
            return confirmed { observe(allowOwned: false) }
        }

        let selectionRequested = originalSelection != editSpan
        if selectionRequested { _ = select(editSpan) }
        let selected = confirmed {
            guard sameApplication() else { return .unsafe }
            guard let current = text(editSpan) else { return .waiting }
            guard current == original else { return .unsafe }
            guard let observed = selection() else { return .waiting }
            if observed == editSpan, focused() { return .ready }
            if observed == editSpan || observed == originalSelection { return .waiting }
            return .unsafe
        }
        guard selected else {
            _ = restore(originalSelection, from: [editSpan], in: editSpan, matching: original,
                        force: selectionRequested && settle != nil)
            trace?(.selectionUnconfirmed)
            return .unsupported
        }

        // A renderer can collapse the selection between AX acknowledgement
        // and the next frame. Never post an insertion to such a selection.
        if let documentLength {
            // AXSelectedText can trail AXSelectedTextRange by one update.
            // Only a missing value may settle. A conflicting value, changed
            // range or changed focus invalidates the operation immediately.
            func matchesSelection() -> Bool {
                guard focused(), selection() == editSpan, currentLength() == documentLength else { return false }
                if let value = selectedText() { return value == original }
                return settle?(3) == true && focused() && selection() == editSpan &&
                    currentLength() == documentLength && text(editSpan) == original && selectedText() == original
            }
            guard matchesSelection(),
                  settle?(8) == true, focused(), selection() == editSpan,
                  matchesSelection() else {
                if focused(), currentLength() == documentLength, selection() == editSpan {
                    _ = restore(originalSelection, from: [editSpan], in: editSpan, matching: original)
                }
                trace?(.prewriteMismatch); return .unsupported
            }
        }
        // Final revalidation immediately before a single write.
        guard focused(), selection() == editSpan, text(editSpan) == original else {
            _ = restore(originalSelection, from: [editSpan], in: editSpan, matching: original)
            trace?(.prewriteMismatch)
            return .unsupported
        }
        let wrote = replace(replacement)
        // A veto or an unsupported setter cannot be an asynchronous write.
        // Do not wait with the word selected or mistake someone else's edit
        // for ours. Only collapse the selection we still demonstrably own.
        guard mayHaveWritten() else {
            if selectionRequested, focused(), selection() == editSpan,
               documentLength == nil || currentLength() == documentLength,
               restore(originalSelection, from: [editSpan], in: editSpan, matching: original) {
                trace?(.writeRejectedRestored)
            } else { trace?(.prewriteMismatch) }
            return .unchanged
        }
        let verified = confirmed {
            guard sameApplication() else { return .unsafe }
            if let expectedLength {
                guard focused(), let size = currentLength() else { return .unsafe }
                if size != expectedLength { return size == documentLength ? .waiting : .unsafe }
            }
            let observed = selection()
            let targetMatches = text(replacementSpan) == replacement
            let originalMatches = text(editSpan) == original
            if targetMatches && !originalMatches { return .ready }
            // Legitimate longer expansions may start with the original;
            // require the setter and the new range/caret as evidence.
            if targetMatches && replacementSpan.length > editSpan.length && wrote,
               observed != editSpan && observed != originalSelection,
               [replacementSpan, insertionCaret, finalSelection].contains(observed) { return .ready }
            guard let observed else { return .waiting }
            return [editSpan, originalSelection, replacementSpan, insertionCaret, finalSelection].contains(observed)
                ? .waiting : .unsafe
        }
        guard verified else {
            if sameApplication(), documentLength == nil || (focused() && currentLength() == documentLength),
               text(editSpan) == original {
                let restored = restore(originalSelection, from: [editSpan], in: editSpan, matching: original,
                                       force: settle != nil)
                if restored, focused(), selection() == originalSelection, text(editSpan) == original {
                    trace?(.writeRejectedRestored)
                    return .unsupported
                }
                trace?(.writeUnconfirmed)
                return .unsupported
            }
            trace?(.writeUnconfirmed)
            return .unconfirmed
        }

        var ownedAfter = [editSpan, replacementSpan, insertionCaret]
        if originalSelection.length == 0, originalSelection.location == editSpan.location + editSpan.length,
           finalSelection == insertionCaret, let last = replacement.last, original.last == last,
           last == " " || last == "\u{00a0}", insertionCaret.location > 0 {
            // Some editors report the caret one character before a verified
            // trailing separator. It belongs to this single completed edit.
            ownedAfter.append(TextSpan(location: insertionCaret.location - 1, length: 0))
        }
        if let expectedLength {
            guard focused(), currentLength() == expectedLength else {
                trace?(.writeUnconfirmed); return .unconfirmed
            }
        }
        let repaired = restore(finalSelection, from: ownedAfter,
                               in: replacementSpan, matching: replacement)
        guard repaired, focused() else { trace?(.caretUnconfirmed); return .unconfirmed }
        if let expectedLength {
            guard settle?(20) == true, focused(), currentLength() == expectedLength,
                  text(replacementSpan) == replacement, let stable = selection() else {
                trace?(.writeUnconfirmed); return .unconfirmed
            }
            if stable != finalSelection {
                // A controlled re-render can reset the caret after the initial
                // echo. Only repair the exact trailing separator of this edit.
                guard originalSelection.length == 0, finalSelection == insertionCaret,
                      stable.length == 0, stable.location == insertionCaret.location - 1,
                      ownedAfter.contains(stable), replacement.last?.isWhitespace == true,
                      restore(finalSelection, from: [stable], in: replacementSpan, matching: replacement),
                      settle?(20) == true, focused(), currentLength() == expectedLength,
                      selection() == finalSelection, text(replacementSpan) == replacement else {
                    trace?(.caretUnconfirmed); return .unconfirmed
                }
            }
        }
        trace?(.applied)
        return .applied
    }
}
