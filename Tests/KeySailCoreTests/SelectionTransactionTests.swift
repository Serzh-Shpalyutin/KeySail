import Foundation
import Testing
import KeySailCore

struct SelectionTransactionTests {
    private final class Editor {
        var document: String
        var range: TextSpan
        var active = true
        var focused = true
        var selectFailsAfterMutation = false
        var focusPopover = false
        var ignoreReplacement = false
        var setterError = false
        var moveOnSelect: TextSpan?
        var refuseCaret = false
        var ignoreNextCaret = false
        var attempts = 0

        init(_ text: String, _ range: TextSpan) { document = text; self.range = range }
        func read(_ span: TextSpan) -> String? {
            guard span.location >= 0, span.length >= 0, span.location + span.length <= document.utf16.count else { return nil }
            return (document as NSString).substring(with: NSRange(location: span.location, length: span.length))
        }
        func select(_ span: TextSpan) -> Bool {
            if ignoreNextCaret && span.length == 0 { ignoreNextCaret = false; return true }
            if refuseCaret && span.length == 0 { return false }
            range = span
            if span.length > 0 {
                if let moveOnSelect { range = moveOnSelect }
                if focusPopover { focused = false }
                if selectFailsAfterMutation { return false }
            } else { focused = true }
            return true
        }
        func replace(_ replacement: String) -> Bool {
            attempts += 1
            if ignoreReplacement { return !setterError }
            document = (document as NSString).replacingCharacters(
                in: NSRange(location: range.location, length: range.length), with: replacement)
            range = TextSpan(location: range.location, length: replacement.utf16.count)
            return !setterError
        }
        func run(original: String = "теперь", replacement: String = "Теперь") -> SelectionTransaction.Outcome {
            let beginning = range
            let span = TextSpan(location: 0, length: original.utf16.count)
            let after = TextSpan(location: beginning.location + replacement.utf16.count - original.utf16.count, length: 0)
            return SelectionTransaction.run(originalSelection: beginning, editSpan: span, original: original,
                replacement: replacement, finalSelection: after,
                focused: { self.active && self.focused }, sameApplication: { self.active },
                selection: { self.range }, text: read, select: select, replace: replace)
        }
    }

    @Test func finderRenamePreservesExtensionAndCaret() {
        let caret = TextSpan(location: 3, length: 0)
        let editor = Editor("туу.txt", caret)
        let result = SelectionTransaction.run(originalSelection: caret, editSpan: .init(location: 0, length: 3),
            original: "туу", replacement: "nee", finalSelection: caret,
            focused: { editor.focused }, sameApplication: { editor.active }, selection: { editor.range },
            text: editor.read, select: editor.select, replace: editor.replace, settle: { _ in true },
            documentLength: 7, currentLength: { editor.document.utf16.count },
            selectedText: { editor.read(editor.range) })
        #expect(result == .applied)
        #expect(editor.document == "nee.txt" && editor.range == caret && editor.attempts == 1)
    }

    @Test func capitalizationPreservesSeparatorWhenEditorIgnoresCaret() throws {
        for separator in [" ", "\u{00a0}", "! ", "» "] {
            let input = "привет" + separator
            let caret = TextSpan(location: input.utf16.count, length: 0)
            let editor = Editor(input, caret)
            let boundary = try #require(SelectionTransaction.includingBoundary(
                span: .init(location: 0, length: 6), original: "привет", replacement: "Привет",
                caret: caret, limit: 32, read: editor.read))
            #expect(boundary.original == input)
            #expect(boundary.replacement == "Привет" + separator)
            // Mimic real editors that set the insertion caret to the end of
            // what was written and ignore a subsequent caret setter.
            var writes = 0
            let outcome = SelectionTransaction.run(originalSelection: caret, editSpan: boundary.span,
                original: boundary.original, replacement: boundary.replacement, finalSelection: caret,
                focused: { true }, sameApplication: { true }, selection: { editor.range },
                text: editor.read, select: { range in
                    if range.length == 0 { return false }
                    return editor.select(range)
                }, replace: { text in
                    writes += 1
                    _ = editor.replace(text)
                    editor.range = .init(location: text.utf16.count, length: 0)
                    return true
                })
            #expect(outcome == .applied)
            #expect(writes == 1)
            #expect(editor.range == caret)
            _ = editor.replace("мир")
            #expect(editor.document == "Привет" + separator + "мир")
        }
    }

    @Test func boundaryDoesNotAbsorbFollowingInputOrUserSelection() {
        for input in ["привет мир ", "привет  ", "привет/ ", "привет\n"] {
            let editor = Editor(input, .init(location: input.utf16.count, length: 0))
            #expect(SelectionTransaction.includingBoundary(span: .init(location: 0, length: 6),
                original: "привет", replacement: "Привет", caret: editor.range,
                limit: 32, read: editor.read) == nil)
        }
        let editor = Editor("привет ", .init(location: 6, length: 1))
        #expect(SelectionTransaction.includingBoundary(span: .init(location: 0, length: 6),
            original: "привет", replacement: "Привет", caret: editor.range,
            limit: 32, read: editor.read) == nil)
    }

    @Test func confirmedWriteRepairsCaretBeforeSeparator() {
        let input = "привет "
        let caret = TextSpan(location: input.utf16.count, length: 0)
        let editor = Editor(input, caret)
        let result = SelectionTransaction.run(originalSelection: caret, editSpan: .init(location: 0, length: 7),
            original: input, replacement: "Привет ", finalSelection: caret,
            focused: { true }, sameApplication: { true }, selection: { editor.range },
            text: editor.read, select: editor.select, replace: { text in
                _ = editor.replace(text)
                editor.range = .init(location: 6, length: 0)
                editor.ignoreNextCaret = true
                return true
            })
        #expect(result == .applied)
        #expect(editor.document == "Привет ")
        #expect(editor.range == caret)
        #expect(editor.attempts == 1)
    }

    @Test func droppedCaretRestorationDoesNotLeaveAWordSelected() {
        let start = TextSpan(location: 4, length: 0)
        for ignored in [true, false] {
            let editor = Editor("туув", start)
            editor.ignoreNextCaret = true
            editor.ignoreReplacement = ignored
            #expect(editor.run(original: "туув", replacement: "need") == (ignored ? .unsupported : .applied))
            #expect(editor.document == (ignored ? "туув" : "need"))
            #expect(editor.range == start)
            #expect(editor.attempts == 1)
        }
    }

    @Test
    func repairsSelectionWhenEditorFails() {
        let input = "теперь "
        let caret = TextSpan(location: input.utf16.count, length: 0)
        let setter = Editor(input, caret)
        setter.selectFailsAfterMutation = true
        #expect(setter.run() == .applied)
        #expect(setter.range == caret)
        #expect(setter.attempts == 1)
        #expect(setter.document == "Теперь ")
        let popover = Editor(input, caret)
        popover.focusPopover = true
        #expect(popover.run() == .unsupported)
        #expect(popover.range == caret)
        #expect(popover.document == input)
        let ignored = Editor(input, caret)
        ignored.ignoreReplacement = true
        #expect(ignored.run() == .unsupported)
        #expect(ignored.range == caret)
        let failedWrite = Editor(input, caret)
        failedWrite.ignoreReplacement = true
        failedWrite.setterError = true
        #expect(failedWrite.run() == .unsupported)
        #expect(failedWrite.range == caret)
    }

    @Test
    func verifiedReplacementAndUnrelatedSelection() {
        let input = "теперь "
        let caret = TextSpan(location: input.utf16.count, length: 0)
        let good = Editor(input, caret)
        #expect(good.run() == .applied)
        #expect(good.document == "Теперь ")
        #expect(good.range == caret)
        let moved = Editor(input, caret)
        moved.moveOnSelect = TextSpan(location: 2, length: 1)
        #expect(moved.run() == .unsupported)
        #expect(moved.range == TextSpan(location: 2, length: 1))
        #expect(moved.attempts == 0)
        let expansion = Editor("hi ", TextSpan(location: 3, length: 0))
        #expect(expansion.run(original: "hi", replacement: "hi there") == .applied)
        #expect(expansion.document == "hi there ")
        #expect(expansion.range == TextSpan(location: 9, length: 0))
        let stubborn = Editor(input, caret)
        stubborn.refuseCaret = true
        #expect(stubborn.run() == .unconfirmed)
    }
}
