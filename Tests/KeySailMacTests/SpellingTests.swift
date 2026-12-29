import Foundation
import Testing
import KeySailCore
@testable import KeySailMac

@MainActor
struct SpellingTests {
    private func model() throws -> FrequencyLanguageModel {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try FrequencyLanguageModel(contentsOf: root.appendingPathComponent("Data/LanguageModel/LanguageModel.json"))
    }

    @Test
    func systemSuggestionsAndSafety() throws {
        let model = try model()
        let planner = SpellingPlanner(model: model)
        let lexicon = SystemLexicon()
        let layout = AutomaticEditPlanner(model: model)
        let examples: [(String, String, InputLanguage)] = [
            ("Замечтательно", "Замечательно", .russian), ("превет", "привет", .russian),
            ("спосибо", "спасибо", .russian), ("хоршо", "хорошо", .russian),
            ("пожалуста", "пожалуйста", .russian), ("сегодя", "сегодня", .russian),
            ("teh", "the", .english), ("recieve", "receive", .english),
            ("wrold", "world", .english), ("helllo", "hello", .english),
            ("seperate", "separate", .english), ("becuase", "because", .english),
            ("freind", "friend", .english), ("probem", "problem", .english),
            ("definately", "definitely", .english), ("wierd", "weird", .english),
        ]
        var hits = 0
        for (original, expected, language) in examples {
            let text = original + " "
            let edit = planner.completedWord(text, start: 0, cursor: text.utf16.count, source: language, lexicon: lexicon)
            if edit?.replacement == expected { hits += 1 }
            // Runtime chooses layout first, so these tokens must not be
            // intercepted by a layout edit.
            let layoutEdit = layout.completedWord(text, start: 0, cursor: text.utf16.count, source: language, lexicon: lexicon)
            #expect(layoutEdit == nil)
            print("SPELL \(original) -> \(edit?.replacement ?? "keep")")
            if let edit { #expect(edit.replacement == expected) }
        }
        print("SPELL hits=\(hits)/\(examples.count)")
        #expect(hits == examples.count)
        // Keep the original public preview assertion alongside the live
        // dictionary checks. No retries or alternate answers are accepted.
        let editor = LocalEditor()
        editor.trusted = false
        editor.secure = true
        let c = ManualCorrectionController(editor: editor, model: model, features: [])
        #expect(c.previewSpelling("превет") == "привет")
        #expect(editor.reads == 0 && editor.revokedAccesses == 0 && editor.writes == 0)
        let text = "Замечтательно! "
        let result = planner.completedWord(text, start: 0, cursor: text.utf16.count, source: .russian, lexicon: lexicon)
        let correction = try #require(result)
        #expect(correction.replacement == "Замечательно")
        #expect(correction.original == "Замечтательно")
        #expect(correction.span.length == "Замечтательно".utf16.count)
        #expect(correction.target == .russian)
        for (text, language) in [
            ("hello ", InputLanguage.english), ("world ", .english), ("привет ", .russian),
            ("Сергей ", .russian), ("James ", .english), ("ghbdtn ", .english), ("руддщ ", .russian),
            ("API ", .english), ("foo@example.com ", .english), ("abc123 ", .english), ("v1.2 ", .english),
            ("my-word ", .english), ("helllo", .english), ("helllo  ", .english),
            ("helloмир ", .english), ("но ", .russian), ("it ", .english)
        ] {
            #expect(planner.completedWord(text, start: 0, cursor: text.utf16.count, source: language, lexicon: lexicon) == nil)
        }
        #expect(planner.completedWord(text, start: 0, cursor: text.utf16.count, source: .russian, lexicon: lexicon, exclusions: ["замечтательно"]) == nil)
        #expect(planner.completedWord(text, start: 0, cursor: text.utf16.count, source: .russian, lexicon: lexicon, undone: correction.span) == nil)
    }

    @Test
    func userDictionaryAndExceptions() throws {
        let planner = SpellingPlanner(model: try model())
        let custom = try #require(UserDictionaryEntry("zorbix", kind: .word))
        let customSource = try #require(UserDictionaryEntry("helllo", kind: .word))
        let vocabulary = UserVocabulary(entries: [custom, customSource])
        let lexicon = UserLexicon(base: SystemLexicon(), vocabulary: vocabulary)
        let typo = "zoribx "
        func fix(_ text: String, exclusions: Set<String> = []) -> ManualEdit? {
            planner.completedWord(text, start: 0, cursor: text.utf16.count,
                                  source: .english, lexicon: lexicon, exclusions: exclusions)
        }
        #expect(fix(typo)?.replacement == "zorbix")
        #expect(fix("helllo ") == nil)
        #expect(fix("zorbix ") == nil)
        #expect(fix(typo, exclusions: ["zoribx"]) == nil)
    }
}

