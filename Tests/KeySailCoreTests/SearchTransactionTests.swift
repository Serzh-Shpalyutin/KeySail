import Testing
import KeySailCore

struct SearchTransactionTests {
    private let yandex = "ru.yandex.desktop.yandex-browser"
    @Test func smartBoxRequiresPositiveIdentification() throws {
        func native(_ labels: [String], app: String = "ru.yandex.desktop.yandex-browser",
                    automatic: Bool = true, writable: Bool = true, confirmed: Bool = true,
                    mode: EditorCompatibility = .automatic) -> EditorAccess? {
            EditorAccess(bundleID: app, automatic: automatic, compatibility: mode, role: "AXComboBox",
                         subrole: nil, metadata: labels, inWebArea: false, editable: true, canSelect: true,
                         canReplace: false, native: confirmed, canSetValue: writable)
        }
        for label in ["Умная строка", "Адресная строка и\u{a0}строка поиска", "Умная адресная строка", "Поиск"] {
            let access = try #require(native([label]))
            #expect(access.queryOnly && access.canWriteQuery)
            #expect(access.write(original: "туув", replacement: "need", tokenEdit: true) == nil)
            #expect(native([label], app: "com.unknown.Editor") == nil)
            #expect(native([label], automatic: false) == nil)
            #expect(native([label], confirmed: false) == nil)
            #expect(native([label], writable: false) == nil)
            #expect(native([label], mode: .standard) == nil)
            for veto in ["Пароль", "OTP", "username", "API key", "credit card", "AXSecureTextField"] {
                #expect(native([label, veto]) == nil)
                #expect(native([label + " " + veto]) == nil)
            }
        }
        for label in ["Адресная строка", "URL field", "", "Message", "Location bar"] {
            #expect(native([label]) == nil)
        }
        let site = try #require(EditorAccess(bundleID: yandex, automatic: true, compatibility: .automatic,
            role: "AXTextField", subrole: "AXSearchField", metadata: [], inWebArea: true, editable: true,
            canSelect: true, canReplace: false, canSetValue: true))
        #expect(!site.queryOnly && site.canWriteQuery)
    }

    private final class Field {
        var document = "туув"
        var caret = TextSpan(location: 4, length: 0)
        var focused = true
        var writes = 0
        var collapses = [TextSpan]()
        var onWrite: ((String) -> Void)?
        var onWait: (() -> Void)?
        var onRead: (() -> Void)?
        func run(_ original: String = "туув", _ replacement: String = "need", span: TextSpan? = nil, repairStartReset: Bool = false) -> SelectionTransaction.Outcome {
            SearchTransaction.run(original: original, replacement: replacement, caret: caret, editSpan: span,
                repairStartReset: repairStartReset,
                focused: { self.focused }, count: { self.document.utf16.count }, selection: { self.caret },
                text: { span in
                    let snapshot = self.document
                    self.onRead?()
                    return span.length == snapshot.utf16.count ? snapshot : nil
                }, write: { value in
                    self.writes += 1
                    if let onWrite = self.onWrite { onWrite(value) } else { self.document = value }
                }, collapse: { self.collapses.append($0); self.caret = $0 },
                settle: { _ in self.onWait?(); return true })
        }
    }

    @Test func queryAndUndoNeverHighlightText() {
        for tail in ["", " ", "\u{a0}"] {
            let field = Field()
            field.document += tail
            field.caret = TextSpan(location: field.document.utf16.count, length: 0)
            #expect(field.run() == .applied)
            #expect(field.document == "need" + tail)
            #expect(field.run("need", "туув") == .applied)
            #expect(field.document == "туув" + tail)
            #expect(field.writes == 2 && field.collapses.isEmpty)
        }
    }

    @Test func nativeSafariAndChromiumCombinedSearch() throws {
        for (browser, labels) in [
            ("com.apple.Safari", ["поле смарт-поиска", "Поиск или\u{a0}имя сайта", "WEB_BROWSER_ADDRESS_AND_SEARCH_FIELD"]),
            ("com.google.Chrome", ["Address and search bar"]),
            ("org.chromium.Chromium", ["Search or type URL"])
        ] {
            let access = try #require(EditorAccess(bundleID: browser, automatic: true, compatibility: .automatic,
                role: "AXTextField", subrole: nil, metadata: labels, inWebArea: false,
                editable: true, canSelect: true, canReplace: false, native: true, canSetValue: true))
            #expect(access.queryOnly && access.canWriteQuery)
            #expect(EditorAccess(bundleID: browser, automatic: true, compatibility: .automatic,
                role: "AXTextField", subrole: nil, metadata: labels + ["Password"], inWebArea: false,
                editable: true, canSelect: true, canReplace: false, native: true, canSetValue: true) == nil)
        }
    }

    @Test func queryPhrasePreservesPrefixAndContinuesAfterFailure() {
        let field = Field()
        field.document = "привет vjq "
        field.caret = TextSpan(location: field.document.utf16.count, length: 0)
        let span = TextSpan(location: 7, length: 3)
        field.onWrite = { _ in }
        #expect(field.run("vjq", "мой", span: span) == .unconfirmed)
        #expect(field.document == "привет vjq ")
        field.onWrite = nil
        #expect(field.run("vjq", "мой", span: span) == .applied)
        #expect(field.document == "привет мой ")
        #expect(field.collapses.isEmpty && field.writes == 2)
        field.document = "example.com vjq "
        field.caret = TextSpan(location: field.document.utf16.count, length: 0)
        #expect(field.run("vjq", "мой", span: .init(location: 12, length: 3)) == .unchanged)
    }

    @Test func yandexNewTabTextAreaAndPhysicalPunctuation() throws {
        let access = try #require(EditorAccess(bundleID: yandex, automatic: true, compatibility: .automatic,
            role: "AXTextArea", subrole: nil, metadata: ["Введите запрос или адрес"], inWebArea: true,
            editable: true, canSelect: true, canReplace: false, canSetValue: true, leaf: true))
        #expect(access.browserSearch && access.queryOnly && access.canWriteQuery)
        #expect(SearchTransaction.accepts("l;tyntkmvtys "))
        #expect(!SearchTransaction.accepts("a.com "))
        #expect(!SearchTransaction.accepts("user@example.com"))
        let field = Field()
        field.document = "l;tynkmvtys "
        field.caret = .init(location: field.document.utf16.count, length: 0)
        #expect(field.run("l;tynkmvtys", "джентльмены") == .applied)
        #expect(field.document == "джентльмены ")
    }

    @Test func delayedWriteAndUnacknowledgedWrite() {
        let field = Field()
        field.onWrite = { _ in }
        #expect(field.run() == .unconfirmed)
        #expect(field.writes == 1 && field.collapses.isEmpty)
        #expect(field.document == "туув")
        field.onWait = { [unowned field] in
            field.document = "need"
            field.caret = TextSpan(location: 0, length: 4)
            field.onWait = nil
        }
        #expect(field.run() == .applied)
        #expect(field.writes == 2)
        #expect(field.collapses == [TextSpan(location: 4, length: 0)])
    }

    @Test func webQueryRepairsInitialOrDelayedCaretResetWithoutRetyping() {
        for tail in ["", " ", "\u{a0}"] {
            for delayed in [false, true] {
                let field = Field()
                field.document = "туув" + tail
                field.caret = TextSpan(location: field.document.utf16.count, length: 0)
                let end = TextSpan(location: field.document.utf16.count, length: 0)
                field.onWrite = { [unowned field] value in
                    field.document = value
                    if delayed {
                        field.onWait = { [unowned field] in
                            field.caret = TextSpan(location: 0, length: 0)
                            field.onWait = nil
                        }
                    } else { field.caret = TextSpan(location: 0, length: 0) }
                }
                #expect(field.run(repairStartReset: true) == .applied)
                #expect(field.document == "need" + tail && field.caret == end)
                #expect(field.writes == 1 && field.collapses == [end])
            }
        }
        let other = Field()
        other.onWrite = { [unowned other] value in
            other.document = value
            other.caret = .init(location: 0, length: 0)
        }
        #expect(other.run() == .unconfirmed && other.collapses.isEmpty)
        let userMoved = Field()
        userMoved.onWrite = { [unowned userMoved] value in
            userMoved.document = value
            userMoved.caret = .init(location: 2, length: 0)
        }
        #expect(userMoved.run(repairStartReset: true) == .unconfirmed && userMoved.collapses.isEmpty)
    }

    @Test func noPartialQueryOrCaretRace() {
        for text in ["туув.ru", "туув/", "туув1", "туув@", "туув\n", "туув next", "туув  ", "друг", "туувX"] {
            let field = Field()
            field.document = text
            #expect(field.run() == .unchanged)
            #expect(field.writes == 0)
        }
        for text in ["test.io", "1234", "user@site", "x", "руen", "a  b", String(repeating: "a", count: 21)] {
            #expect(!SearchTransaction.accepts(text))
        }
        for action in 0...2 {
            let field = Field()
            field.onRead = { [unowned field] in
                if action == 0 { field.document += "а" }
                if action == 1 { field.focused = false }
                if action == 2 { field.caret = TextSpan(location: 0, length: 4) }
            }
            #expect(field.run() == .unchanged)
            #expect(field.writes == 0 && field.collapses.isEmpty)
        }
        let typed = Field()
        typed.onWrite = { [unowned typed] in typed.document = $0 + "x" }
        #expect(typed.run() == .unconfirmed)
        #expect(typed.document == "needx" && typed.collapses.isEmpty && typed.writes == 1)
    }
}
