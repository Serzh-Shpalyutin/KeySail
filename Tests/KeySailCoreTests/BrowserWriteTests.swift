import Foundation
import KeySailCore
import Testing

struct BrowserWriteTests {
    @Test func noKeyboardInsertionWithStaleAXSelection() throws {
        for app in ["com.google.Chrome", "ru.yandex.desktop.yandex-browser", "com.apple.Safari", "com.openai.codex"] {
            let access = try #require(EditorAccess(bundleID: app, automatic: true, compatibility: .automatic,
                role: "AXTextArea", subrole: nil, metadata: ["Message"], inWebArea: true, editable: true,
                canSelect: true, canReplace: true))
            // AX still reports 0..7, the renderer already collapsed at 7.
            var renderer = "привет "
            let route = access.write(original: "привет", replacement: "Привет", tokenEdit: true)
            if route == .unicode { renderer += "Привет " }
            #expect(renderer == "привет ")
            #expect(access.write(original: "привет", replacement: "Привет", tokenEdit: true,
                                 preferred: .unicode) != .unicode)
        }
    }

    @Test func aTransientAXEchoDoesNotCountAsSuccess() {
        let caret = TextSpan(location: 5, length: 0)
        var document = "туув "
        var writes = 0
        let result = SearchTransaction.run(original: "туув", replacement: "need", caret: caret,
            focused: { true }, count: { document.utf16.count }, selection: { caret }, text: { _ in document },
            write: { writes += 1; document = $0 }, collapse: { _ in Issue.record("Unexpected movement") },
            settle: { _ in document = "туув "; return true })
        #expect(result == .unconfirmed)
        #expect(writes == 1)
    }
    @Test func leafEditorsPreserveCursorAndUndo() throws {
        for app in ["com.google.Chrome", "ru.yandex.desktop.yandex-browser", "com.apple.Safari", "com.openai.codex"] {
            for leaf in [false, true] {
                let field = try #require(EditorAccess(bundleID: app, automatic: true, compatibility: .automatic,
                    role: "AXTextArea", subrole: nil, metadata: ["Сообщение"], inWebArea: true, editable: true,
                    canSelect: true, canReplace: true, canSetValue: true, leaf: leaf))
                #expect(field.plainValue == leaf)
                #expect(field.write(original: "привет", replacement: "Привет", tokenEdit: true) == .selection)
            }
        }
        for (prefix, original, replacement, tail) in [
            ("", "привет", "Привет", " "), ("", "Ghbdtn", "Привет", "\u{a0}"),
            ("hello ", "vjq", "мой", " "), ("", "туув", "need", " "),
            ("", "привт", "привет", "! "), ("Hi ", "друк", "друг", " мой "),
            ("", "Рш ьн", "Hi my", " ")
        ] {
            var document = prefix + original + tail
            var range = TextSpan(location: document.utf16.count, length: 0)
            var writes = 0
            func run(_ from: String, _ to: String) -> SelectionTransaction.Outcome {
                SearchTransaction.run(original: from, replacement: to, caret: range,
                    editSpan: .init(location: prefix.utf16.count, length: from.utf16.count), field: .plain,
                    focused: { true }, count: { document.utf16.count }, selection: { range },
                    text: { _ in document }, write: { value in
                        writes += 1
                        document = value
                        range = TextSpan(location: value.utf16.count - 1, length: 0)
                    }, collapse: { #expect($0.length == 0); range = $0 }, settle: { _ in true })
            }
            #expect(run(original, replacement) == .applied)
            #expect(document == prefix + replacement + tail)
            #expect(range.location == document.utf16.count && range.length == 0)
            #expect(run(replacement, original) == .applied)
            #expect(document == prefix + original + tail)
            #expect(writes == 2 && range.location == document.utf16.count)
        }
    }

    @Test func rendererSelectionMustBeRealAndStable() {
        enum Race: CaseIterable { case collapsed, focus, noSelectionText, typed, rollback, duplicate, normal }
        for race in Race.allCases {
            var document = "привет "
            let caret = TextSpan(location: 7, length: 0)
            let span = TextSpan(location: 0, length: 7)
            var range = caret
            var focus = true
            var writes = 0
            let result = SelectionTransaction.run(originalSelection: caret, editSpan: span,
                original: document, replacement: "Привет ", finalSelection: caret,
                focused: { focus }, sameApplication: { true }, selection: { range },
                text: { _ in String(document.prefix(7)) },
                select: { range = $0; return true }, replace: { value in
                    writes += 1
                    document = value
                    range = caret
                    return true
                }, settle: { delay in
                    if delay == 8 {
                        switch race {
                        case .collapsed: range = caret
                        case .focus: focus = false
                        case .typed: document += "м"; range = .init(location: 8, length: 0)
                        default: break
                        }
                    } else if delay == 20 {
                        if race == .rollback { document = "привет " }
                        if race == .duplicate { document += "Привет " }
                    }
                    return true
                }, documentLength: 7, currentLength: { document.utf16.count },
                selectedText: { race == .noSelectionText ? nil : "привет " })
            #expect((result == .applied) == (race == .normal))
            #expect(writes == ([Race.rollback, .duplicate, .normal].contains(race) ? 1 : 0))
            if race == .typed { #expect(document == "привет м" && range.location == 8) }
            if race == .normal { #expect(document == "Привет " && range == caret) }
            if race == .noSelectionText { #expect(range == caret) }
        }
    }

    @Test func spaceCanArriveAfterReleaseAndBeforeTheNextKey() {
        var time = 0
        var checks = 0
        for delay in BoundaryTiming.delays(remote: true) {
            time += delay
            let ready = time >= 48
            let state = BoundaryTiming.state(anchor: 4, cursor: ready ? 5 : 4, endsInSpace: ready)
            if state == .ready { checks += 1; break }
            #expect(state == .waiting)
        }
        #expect(checks == 1)
        #expect(BoundaryTiming.state(anchor: 4, cursor: 6, endsInSpace: false) == .discard)
    }

    @Test func noReplacementOverSuggestionOrAfterNewInput() {
        let start = TextSpan(location: 7, length: 0)
        for action in 0...3 {
            var doc = "привет "
            var caret = start
            var focus = true
            var writes = 0
            let result = SearchTransaction.run(original: "привет", replacement: "Привет", caret: start,
                field: .plain, focused: { focus }, count: { doc.utf16.count }, selection: { caret },
                text: { _ in
                    let before = doc
                    if action == 0 { doc += "м" }
                    if action == 1 { caret = .init(location: 4, length: 3) }
                    if action == 2 { focus = false }
                    if action == 3 { doc = "спасибо" }
                    return before
                }, write: { _ in writes += 1 }, collapse: { _ in Issue.record("Unexpected caret change") },
                settle: { _ in true })
            #expect(result == .unchanged && writes == 0)
        }
    }
    @Test func delayedRenderMovesCaretBeforeSpaceOnlyOnce() {
        for valueRoute in [false, true] {
            var document = "привет "
            let end = TextSpan(location: 7, length: 0)
            var cursor = end
            var writes = 0
            var rendered = false
            func wait(_ delay: Int) -> Bool {
                if delay == 20 && !rendered {
                    rendered = true
                    cursor = TextSpan(location: 6, length: 0)
                }
                return true
            }
            let outcome: SelectionTransaction.Outcome
            if valueRoute {
                outcome = SearchTransaction.run(original: "привет", replacement: "Привет", caret: end,
                    field: .plain, focused: { true }, count: { document.utf16.count }, selection: { cursor },
                    text: { _ in document }, write: { writes += 1; document = $0 },
                    collapse: { cursor = $0 }, settle: wait)
            } else {
                outcome = SelectionTransaction.run(originalSelection: end, editSpan: .init(location: 0, length: 7),
                    original: document, replacement: "Привет ", finalSelection: end,
                    focused: { true }, sameApplication: { true }, selection: { cursor },
                    text: { _ in document }, select: { cursor = $0; return true },
                    replace: { writes += 1; document = $0; cursor = end; return true },
                    settle: wait, documentLength: 7, currentLength: { document.utf16.count },
                    selectedText: { document })
            }
            #expect(rendered && writes == 1 && outcome == .applied && cursor == end)
            #expect(document == "Привет ")
        }
    }
}
