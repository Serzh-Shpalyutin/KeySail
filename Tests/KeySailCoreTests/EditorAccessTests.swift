import Foundation
import Testing
@testable import KeySailCore

struct EditorAccessTests {
    private let browsers = [
        "com.google.Chrome", "com.apple.Safari", "org.mozilla.firefox", "com.microsoft.edgemac",
        "com.brave.Browser", "company.thebrowser.Browser", "com.operasoftware.Opera",
        "ru.yandex.desktop.yandex-browser", "com.vivaldi.Vivaldi", "org.chromium.Chromium"
    ]
    private func access(_ label: String, app: String = "com.google.Chrome", web: Bool = true,
                        role: String = "AXTextField", subrole: String? = nil,
                        mode: EditorCompatibility = .automatic, automatic: Bool = true,
                        editable: Bool? = nil, select: Bool = true, replace: Bool = true) -> EditorAccess? {
        EditorAccess(bundleID: app, automatic: automatic, compatibility: mode, role: role,
                     subrole: subrole, metadata: [label], inWebArea: web,
                     editable: editable, canSelect: select, canReplace: replace)
    }

    @Test func siteSearchIsNotTheOmnibox() throws {
        for browser in browsers {
            for automatic in [false, true] {
                for label in ["Поиск", "search_query", "Найти на сайте", "Введите запрос",
                              "Comment", "Write a message", "Заголовок"] {
                    #expect(access(label, app: browser, automatic: automatic) != nil)
                    #expect(access(label, app: browser, web: false, automatic: automatic) == nil)
                }
                #expect(access("", app: browser, subrole: "AXSearchField", automatic: automatic) != nil)
                #expect(access("Поиск", app: browser, web: false, subrole: "AXSearchField",
                               mode: .enhanced, automatic: automatic) == nil)
                #expect(access("", app: browser, automatic: automatic) == nil)
                #expect(access("Search", app: browser, mode: .standard, automatic: automatic) == nil)
                #expect(access("Search", app: browser, role: "AXComboBox",
                               subrole: "AXSearchField", automatic: automatic) != nil)
                #expect(access("Search", app: browser, role: "AXGroup", editable: false) == nil)
                #expect(access("Message", app: browser, role: "AXGroup", editable: true) != nil)
            }
        }
        #expect(access("Поиск", app: "com.example.notes", web: false) != nil)
        #expect(access("Message", role: "AXWebArea") == nil)
        #expect(access("Message", role: "AXStaticText") == nil)
        #expect(access("Message", editable: false) == nil)
        #expect(access("Search", select: false) == nil)
        #expect(access("Search", role: "AXTextArea", mode: .standard) == nil)
    }

    @Test func nativePlainAndBrowserToolbarWithNoSelectedTextSetter() {
        let native = EditorAccess(bundleID: "com.example.messenger", automatic: true, compatibility: .automatic,
            role: "AXTextField", subrole: nil, metadata: ["Message"], inWebArea: false,
            editable: true, canSelect: true, canReplace: false, native: true, canSetValue: true)
        #expect(native?.plainValue == true && native?.verifiedKeyboardSuffix == true)
        let toolbar = EditorAccess(bundleID: "ru.yandex.desktop.yandex-browser", automatic: true, compatibility: .automatic,
            role: "AXTextField", subrole: nil, metadata: [], inWebArea: false,
            editable: nil, canSelect: true, canReplace: false, native: true, canSetValue: true, nativeToolbar: true)
        #expect(toolbar?.queryOnly == true && toolbar?.canWriteQuery == true)
        let unverified = EditorAccess(bundleID: "ru.yandex.desktop.yandex-browser", automatic: true, compatibility: .automatic,
            role: "AXTextField", subrole: nil, metadata: [], inWebArea: false,
            editable: nil, canSelect: true, canReplace: false, native: true, canSetValue: true)
        #expect(unverified == nil)
        for app in ["com.example.messenger", "ru.yandex.desktop.yandex-browser"] {
            let secret = EditorAccess(bundleID: app, automatic: true, compatibility: .automatic,
                role: "AXTextField", subrole: "AXSecureTextField", metadata: ["Password"], inWebArea: false,
                editable: true, canSelect: true, canReplace: false, native: true, canSetValue: true, nativeToolbar: true)
            #expect(secret == nil)
        }
    }

    @Test func nativeOmniboxExactLabelsAreNotCredentialFields() {
        let app = "ru.yandex.desktop.yandex-browser"
        for label in ["Адресная строка", "Address bar", "Location bar", "URL field", "omnibox"] {
            let outer = EditorAccess(bundleID: app, automatic: true, compatibility: .automatic,
                role: "AXTextField", subrole: nil, metadata: [label], inWebArea: false,
                editable: true, canSelect: true, canReplace: true, native: true,
                canSetValue: true, nativeToolbar: true)
            #expect(outer?.canWriteQuery == true)
            let inner = EditorAccess(bundleID: app, automatic: true, compatibility: .automatic,
                role: "AXTextField", subrole: nil, metadata: [label], inWebArea: true,
                editable: true, canSelect: true, canReplace: true, canSetValue: true)
            #expect(inner == nil)
            for unsafe in ["Password", "one-time-code", "Номер карты"] {
                let protected = EditorAccess(bundleID: app, automatic: true, compatibility: .automatic,
                    role: "AXTextField", subrole: nil, metadata: [label, unsafe], inWebArea: false,
                    editable: true, canSelect: true, canReplace: true, native: true,
                    canSetValue: true, nativeToolbar: true)
                #expect(protected == nil)
            }
        }
    }

    @Test func populatedBrowserQueryHasStaticTextChildButNotStructuredEditor() {
        for label in ["Введите запрос или адрес", "Search query"] {
            func access(_ textOnly: Bool, label: String, role: String = "AXTextArea") -> EditorAccess? {
                EditorAccess(bundleID: "ru.yandex.desktop.yandex-browser", automatic: true,
                    compatibility: .automatic, role: role, subrole: nil, metadata: [label],
                    inWebArea: true, editable: true, canSelect: true, canReplace: true,
                    canSetValue: true, leaf: false, textOnlySearchArea: textOnly)
            }
            #expect(access(true, label: label)?.canWriteQuery == true)
            #expect(access(false, label: label)?.canWriteQuery == false)
            #expect(access(true, label: "Message")?.canWriteQuery == false)
            #expect(access(true, label: label + " Password") == nil)
            #expect(access(true, label: label, role: "AXGroup")?.canWriteQuery != true)
        }
    }

    @Test func protectionWinsOverSearchAndCompatibility() {
        let terms = ["Password", "current-password", "newPassword", "Passphrase", "one-time-code",
                     "OTP", "PIN", "pinCode", "verification code", "card_number", "cc-csc", "CC-EXP",
                     "cc-number", "CVV", "CVC", "username", "login", "userEmail", "phone",
                     "Пароль", "Одноразовый код", "Код подтверждения", "Телефон", "Номер карты",
                     "секрет", "Код из СМС", "API_key", "private-key", "seed phrase",
                     "Search or type URL", "Location bar", "Адресная строка", "omnibox", "terminal"]
        for mode in EditorCompatibility.allCases {
            for automatic in [true, false] {
                for label in terms {
                    #expect(access("search " + label, subrole: "AXSearchField",
                                   mode: mode, automatic: automatic) == nil)
                    #expect(access(label, app: "com.example.Editor", web: false, role: "AXTextArea",
                                   mode: mode, automatic: automatic) == nil)
                }
                #expect(access("Message", subrole: "AXSecureTextField", mode: mode, automatic: automatic) == nil)
                for app in ["com.apple.Terminal", "com.1password.1password", "com.bitwarden.desktop"] {
                    #expect(access("Search", app: app, mode: mode, automatic: automatic) == nil)
                }
            }
        }
    }

    @Test func chooseExactlyOneVerifiedRoute() throws {
        let direct = try #require(access("Search"))
        #expect(direct.write(original: "туув", replacement: "need", tokenEdit: true) == .selection)
        let web = try #require(access("Search", replace: false))
        #expect(web.delayed)
        #expect(web.write(original: "туув", replacement: "need", tokenEdit: true) == nil)
        #expect(web.write(original: "need", replacement: "туув", tokenEdit: true) == nil)
        #expect(web.write(original: "туув", replacement: "need", tokenEdit: false) == nil)
        for word in ["", "abc123", "hello world", "a@b", "a\nb", "💳", String(repeating: "a", count: 21)] {
            #expect(web.write(original: word, replacement: "word", tokenEdit: true) == nil)
            #expect(web.write(original: "word", replacement: word, tokenEdit: true) == nil)
        }
        #expect(access("Note", app: "com.example.Editor", web: false, replace: false) == nil)
        let native = try #require(access("Note", app: "com.example.Editor", web: false, mode: .enhanced, replace: false))
        #expect(native.write(original: "ghbdtn", replacement: "привет", tokenEdit: true) == .unicode)
        #expect(access("Search", mode: .enhanced, select: false, replace: false) == nil)
    }

    @Test func richEditorsNeverPostKeyboardEvents() throws {
        for app in ["com.google.Chrome", "com.openai.codex"] {
            let rich = try #require(access("Message", app: app, role: "AXTextArea"))
            #expect(rich.write(original: "ghbdtn", replacement: "привет", tokenEdit: true) == .selection)
            #expect(rich.write(original: "ghbdtn", replacement: "привет", tokenEdit: true,
                               preferred: .selection) == .selection)
            #expect(rich.write(original: "ghbdtn", replacement: "привет", tokenEdit: true,
                               canPostUnicode: false) == .selection)
            #expect(rich.write(original: "hello world", replacement: "привет мир", tokenEdit: false) == .selection)
            let standard = try #require(access("Message", app: app, role: "AXTextArea", mode: .standard))
            #expect(standard.write(original: "ghbdtn", replacement: "привет", tokenEdit: true, preferred: .unicode) == .selection)
        }
    }

    @Test func traceAllowsOnlyVerifiedRestoredRejection() {
        let span = TextSpan(location: 0, length: 6)
        let caret = TextSpan(location: 7, length: 0)
        var selection = caret
        var stages = [SelectionTransaction.Stage]()
        var writes = 0
        let result = SelectionTransaction.run(originalSelection: caret, editSpan: span,
            original: "ghbdtn", replacement: "привет", finalSelection: caret,
            focused: { true }, sameApplication: { true }, selection: { selection },
            text: { _ in "ghbdtn" }, select: { selection = $0; return true },
            replace: { _ in writes += 1; return false }, trace: { stages.append($0) })
        #expect(result == .unsupported && stages == [.writeRejectedRestored])
        #expect(writes == 1 && selection == caret)
        stages = []; writes = 0
        let abandoned = SelectionTransaction.run(originalSelection: caret, editSpan: span,
            original: "ghbdtn", replacement: "привет", finalSelection: caret,
            focused: { true }, sameApplication: { true }, selection: { selection },
            text: { _ in "ghbdtn" }, select: { _ in false },
            replace: { _ in writes += 1; return false }, trace: { stages.append($0) })
        #expect(abandoned == .unsupported && stages == [.selectionUnconfirmed])
        #expect(writes == 0 && selection == caret)
    }

    @Test func boundedReadsAndWebBoundary() throws {
        let span = TextSpan(location: 2, length: 3)
        var calls = 0
        func attributed() -> String { calls += 1; return "🙂a" }
        #expect(EditorAccess.read(span, limit: 2, plain: { nil }, attributed: attributed) == nil)
        #expect(EditorAccess.read(span, limit: 3, plain: { "ab" }, attributed: attributed) == nil)
        #expect(EditorAccess.read(span, limit: 3, plain: { "abc" }, attributed: attributed) == "abc")
        #expect(calls == 0)
        #expect(EditorAccess.read(span, limit: 3, plain: { nil }, attributed: attributed) == "🙂a")
        #expect(calls == 1)
        let web = try #require(access("Search"))
        let native = try #require(access("", app: "com.apple.TextEdit", web: false))
        let suffix = "🙂\u{00a0}туув\u{00a0}"
        #expect(web.planningSuffix(suffix) == "🙂\u{00a0}туув ")
        #expect(native.planningSuffix(suffix) == suffix)
    }
}
