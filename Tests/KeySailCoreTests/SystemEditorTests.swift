import Testing
@testable import KeySailCore

struct SystemEditorTests {
    private func access(_ bundle: String, _ label: String, native: Bool = true,
                        role: String = "AXTextField", subrole: String? = nil,
                        select: Bool = true, replace: Bool = true, writable: Bool = true) -> EditorAccess? {
        EditorAccess(bundleID: bundle, automatic: true, compatibility: .automatic,
            role: role, subrole: subrole, metadata: [label], inWebArea: false,
            editable: true, canSelect: select, canReplace: replace, native: native, canSetValue: writable)
    }
    @Test func systemSearchIsScopedAndSecure() throws {
        for app in ["com.apple.Spotlight", "com.apple.campo", "com.apple.finder"] {
            let route = try #require(access(app, "Поиск"))
            #expect(route.systemSearch && route.queryOnly && route.canWriteQuery && route.remote)
            #expect(route.write(original: "туув", replacement: "need", tokenEdit: false) == nil)
            #expect(access(app, "Введите пароль", subrole: "AXSearchField") == nil)
            #expect(access(app, "Search", native: false) == nil)
            #expect(access(app, "Search", subrole: "AXSecureTextField") == nil)
            #expect(access(app, "Search", select: false, replace: false) == nil)
        }
        #expect(access("com.apple.spotlight", "Result", role: "AXButton") == nil)
        #expect(access("com.apple.systemuiserver", "Search") == nil)
        #expect(access("com.apple.spotlight.fake", "Search")?.systemSearch != true)
        #expect(access("com.apple.spotlight", "Action") == nil)
        #expect(access("com.apple.campo", "Message") == nil)
        #expect(access("com.apple.campo", "Result", role: "AXButton") == nil)
        #expect(access("com.apple.campo.fake", "Search")?.systemSearch != true)
    }
    @Test func finderDoesNotRewriteEntireFilename() throws {
        let route = try #require(access("com.apple.finder", "Name"))
        #expect(route.systemFilename && route.layoutOnly && !route.plainValue && !route.canWriteQuery)
        #expect(route.write(original: "ghbdtn", replacement: "привет", tokenEdit: true, canPostUnicode: false) == .selection)
        #expect(access("com.apple.finder", "Name", select: false) == nil)
        #expect(access("com.apple.finder", "PathTextField") == nil)
        #expect(access("com.apple.finder", "Name", subrole: "AXSecureTextField") == nil)
    }
    @Test func spotlightCompletionUsesOnlyTypedPrefix() {
        var document = "туув — arbitrary completion"
        var selected = TextSpan(location: 4, length: document.utf16.count - 4)
        var writes = 0
        var focus = true
        func run() -> SelectionTransaction.Outcome {
            SearchTransaction.completePrefix(original: "туув", replacement: "need", selection: selected,
                editSpan: .init(location: 0, length: 4), focused: { focus },
                count: { document.utf16.count }, selected: { selected },
                text: { span in
                    guard span.location == 0, span.length == 4 else { Issue.record("Completion must not be read"); return nil }
                    return String(document.prefix(4))
                }, write: { value in
                    writes += 1
                    document = value + " for speed"
                    selected = .init(location: 4, length: 10)
                }, collapse: { selected = $0 }, settle: { _ in true })
        }
        #expect(run() == .applied && document == "need for speed" && writes == 1)
        document = "туув — arbitrary completion"
        selected = .init(location: 4, length: document.utf16.count - 5)
        #expect(run() == .unchanged && writes == 1)
        selected = .init(location: 4, length: document.utf16.count - 4)
        focus = false
        #expect(run() == .unchanged && writes == 1)
    }
}
