import Foundation
import Testing
import KeySailCore

struct DelayedSelectionTests {
    private final class Editor {
        let start = TextSpan(location: 7, length: 0)
        let span = TextSpan(location: 0, length: 7)
        var range = TextSpan(location: 7, length: 0)
        var document = "теперь "
        var pending: TextSpan?
        var nextText: String?
        var writes = 0
        var waits = 0
        var delaySelection = true
        var stuckSelection = false
        var moveDuringWait = false
        func text(_ span: TextSpan) -> String? {
            guard span.location >= 0, span.length >= 0, span.location + span.length <= document.utf16.count else { return nil }
            return (document as NSString).substring(with: NSRange(location: span.location, length: span.length))
        }
        func select(_ range: TextSpan) -> Bool {
            // The editor acknowledges but hasn't reflected selection yet.
            pending = range
            if !delaySelection { self.range = range }
            return true
        }
        func replace(_ value: String) -> Bool {
            writes += 1
            nextText = value
            return true
        }
        func settle(_ delay: Int) -> Bool {
            waits += 1
            if moveDuringWait {
                range = TextSpan(location: 2, length: 0)
                pending = nil
                return true
            }
            if let pending, !stuckSelection {
                range = pending
                self.pending = nil
            } else if let nextText {
                document = nextText
                range = TextSpan(location: nextText.utf16.count, length: 0)
                self.nextText = nil
            }
            return true
        }
        func run() -> SelectionTransaction.Outcome {
            SelectionTransaction.run(originalSelection: start, editSpan: span,
                original: "теперь ", replacement: "Теперь ", finalSelection: start,
                focused: { true }, sameApplication: { true }, selection: { self.range }, text: text,
                select: select, replace: replace, settle: settle)
        }
    }

    @Test
    func waitsForDelayedSelectionAndOneWrite() {
        let editor = Editor()
        #expect(editor.run() == .applied)
        #expect(editor.writes == 1)
        #expect(editor.document == "Теперь ")
        #expect(editor.range == editor.start)
        #expect(editor.waits >= 2)
    }

    @Test
    func timeoutCancelsPendingSelectionAndTypingIsNotOverwritten() {
        let editor = Editor()
        editor.stuckSelection = true
        #expect(editor.run() == .unsupported)
        #expect(editor.writes == 0)
        #expect(editor.pending == editor.start)
        #expect(editor.document == "теперь ")
        let moved = Editor()
        moved.moveDuringWait = true
        #expect(moved.run() == .unsupported)
        #expect(moved.writes == 0)
        #expect(moved.range == TextSpan(location: 2, length: 0))
        #expect(moved.document == "теперь ")
    }
}
