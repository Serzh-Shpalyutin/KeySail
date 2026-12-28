import Foundation
import Testing
import KeySailCore
@testable import KeySailMac

private struct DictionaryFixtureLexicon: Lexicon {
    func status(of word: String, in language: InputLanguage) -> WordStatus {
        let known: Set<String> = language == .english ? ["hello", "you", "if", "friend"] : ["привет", "мир"]
        return known.contains(word.lowercased()) ? .known : .unknown
    }
}

@MainActor
struct UserDictionaryTests {
    @Test
    func localPersistenceValidationAndIndependentUndoMemory() throws {
        let suite = "local.keysail.test." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UserDictionaryStore(defaults: defaults)
        #expect(store.add("  Кварфин  ", kind: .word) == .added)
        #expect(store.add("кварфин", kind: .word) == .duplicate)
        #expect(store.add("zorbix", kind: .word) == .added)
        #expect(store.add("abв", kind: .word) == .invalid)
        #expect(store.add("two words", kind: .word) == .invalid)
        #expect(store.add("API_v2", kind: .exception) == .added)
        #expect(store.add("ghbdtn", kind: .exception) == .added)
        #expect(store.add("ghbdtn", kind: .word) == .added)
        let reopened = UserDictionaryStore(defaults: defaults)
        #expect(reopened.entries == store.entries)
        let vocab = UserVocabulary(entries: reopened.entries)
        #expect(vocab.contains("КВАРФИН", in: .russian))
        #expect(!vocab.contains("Кварфин", in: .english))
        #expect(vocab.hasPrefix("квар", in: .russian))
        #expect(vocab.exceptions == ["api_v2", "ghbdtn"])
        let learned = LearnedExceptions(defaults: defaults)
        learned.enabled = true
        learned.record(original: "rfr", source: .english)
        learned.reset()
        #expect(UserDictionaryStore(defaults: defaults).entries.count == 5)
        let entry = try #require(reopened.entries.first)
        reopened.remove(entry)
        #expect(UserDictionaryStore(defaults: defaults).entries.count == 4)
    }

    @Test
    func dictionaryAndExceptionsInAutomaticPlanner() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let model = try FrequencyLanguageModel(contentsOf: root.appendingPathComponent("Data/LanguageModel/LanguageModel.json"))
        let planner = AutomaticEditPlanner(model: model)
        let ru = try #require(UserDictionaryEntry("кварфин", kind: .word))
        let en = try #require(UserDictionaryEntry("zorbix", kind: .word))
        let keep = try #require(UserDictionaryEntry("ghbdtn", kind: .exception))
        let prefix = try #require(UserDictionaryEntry("руддщx", kind: .exception))
        let extended = try #require(UserDictionaryEntry("ghbdtnx", kind: .word))
        let vocab = UserVocabulary(entries: [ru, en, keep, prefix, extended])
        let lexicon = UserLexicon(base: DictionaryFixtureLexicon(), vocabulary: vocab)
        func space(_ text: String, _ source: InputLanguage, excluding: Set<String> = vocab.exceptions) -> ManualEdit? {
            planner.completedWord(text + " ", start: 0, cursor: text.utf16.count + 1,
                                  source: source, lexicon: lexicon, exclusions: excluding, contextExclusions: excluding)
        }
        func early(_ text: String, _ source: InputLanguage) -> ManualEdit? {
            planner.partialWord(text, start: 0, cursor: text.utf16.count,
                                source: source, lexicon: lexicon, exclusions: vocab.exceptions)
        }
        for word in [ru, en] {
            let language = try #require(word.language)
            let wrong = try #require(LayoutConverter().convert(word.text, from: language))
            #expect(space(wrong, language.opposite)?.replacement == word.text)
            #expect(space(word.text, language) == nil)
            #expect(early(wrong, language.opposite) == nil)
        }
        #expect(space("ghbdtn", .english) == nil)
        #expect(space("Ghbdtn,", .english) == nil)
        #expect(space("ghbdtn мир", .russian) == nil)
        #expect(early("ghbdtn", .english) == nil)
        #expect(early("руддщ", .russian) == nil)
        let prefixOnly = UserVocabulary(entries: [extended])
        let prefixLexicon = UserLexicon(base: DictionaryFixtureLexicon(), vocabulary: prefixOnly)
        #expect(planner.partialWord("ghbdtn", start: 0, cursor: 6, source: .english, lexicon: prefixLexicon) == nil)
        #expect(planner.completedWord("ghbdtn ", start: 0, cursor: 7, source: .english, lexicon: prefixLexicon)?.replacement == "привет")
        // A word in both tabs is kept, even against a custom or system target.
        let conflict = UserVocabulary(entries: [try #require(UserDictionaryEntry("ghbdtn", kind: .word)), keep])
        #expect(planner.completedWord("ghbdtn ", start: 0, cursor: 7, source: .english,
                lexicon: UserLexicon(base: DictionaryFixtureLexicon(), vocabulary: conflict),
                exclusions: conflict.exceptions) == nil)
    }
}

