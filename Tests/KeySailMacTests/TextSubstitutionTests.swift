import Foundation
import Testing
import KeySailCore
@testable import KeySailMac

@MainActor
struct TextSubstitutionTests {
    @Test
    func exactTokensRangesAndUndo() throws {
        let phrase = try #require(TextSubstitutionRule(";hello", replacement: "Добрый день!"))
        let override = try #require(TextSubstitutionRule("ghbdtn", replacement: "Моя фраза"))
        let emoji = try #require(TextSubstitutionRule(":smile:", replacement: "😀"))
        let planner = TextSubstitutionPlanner(rules: TextSubstitutionRule.examples + [phrase, override, emoji])
        for (text, original, expected) in [
            ("P- ", "P-", "₽"), ("Р- ", "Р-", "₽"), ("100 P- ", "P-", "₽"),
            ("Привет -> ", "->", "→"), ("🙂 ;hello ", ";hello", "Добрый день!"),
            ("ghbdtn ", "ghbdtn", "Моя фраза"), (":smile: ", ":smile:", "😀")
        ] {
            let edit = try #require(planner.completedWord(text, start: 0, cursor: text.utf16.count, source: .english))
            #expect(edit.original == original)
            #expect(edit.replacement == expected)
            #expect(edit.target == .english)
            #expect((text as NSString).substring(with: NSRange(location: edit.span.location, length: edit.span.length)) == original)
            #expect(edit.replacementSpan.length == expected.utf16.count)
            #expect(planner.completedWord(text, start: 0, cursor: text.utf16.count, source: .english, undone: edit.span) == nil)
        }
        for text in ["p- ", "abcP- ", "P-, ", ";hello", ";hello  ", "https://x/P- ", "->x ", ""] {
            #expect(planner.completedWord(text, start: 0, cursor: text.utf16.count, source: .english) == nil)
        }
        #expect(planner.completedWord("P- ", start: 20, cursor: 23, source: .english) == nil)
        #expect(planner.completedWord(" P- ", start: 20, cursor: 24, source: .russian)?.target == .russian)
        #expect(planner.protectsPartial("тест ghb"))
        #expect(planner.protectsPartial(";hel"))
        #expect(!planner.protectsPartial("hello "))
        #expect(!planner.protectsPartial("p"))
    }

    @Test
    func localRulesEditDeletePersistence() throws {
        let suite = "local.keysail.test.substitution." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = TextSubstitutionStore(defaults: defaults)
        #expect(store.rules.count == 3)
        #expect(store.save("P-", replacement: "руб.") == .duplicate)
        #expect(store.save("a b", replacement: "hello") == .invalid)
        #expect(store.save("a", replacement: "") == .invalid)
        #expect(store.save("a", replacement: "hi\nthere") == .invalid)
        #expect(store.save("a", replacement: "a") == .invalid)
        #expect(store.save("a", replacement: String(repeating: "a", count: 129)) == .invalid)
        #expect(store.save(";hi", replacement: "Привет, как дела?") == .saved)
        #expect(store.save(";hello", replacement: "Добрый день!", editing: ";hi") == .saved)
        #expect(store.save("P-", replacement: "text", editing: ";hello") == .duplicate)
        let reopened = TextSubstitutionStore(defaults: defaults)
        #expect(reopened.rules == store.rules)
        #expect(reopened.rules.last?.trigger == ";hello")
        for rule in reopened.rules { reopened.remove(rule) }
        #expect(TextSubstitutionStore(defaults: defaults).rules.isEmpty)
    }
}
