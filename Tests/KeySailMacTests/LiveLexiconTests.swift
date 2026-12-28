import Foundation
import Testing
import KeySailCore
import KeySailMac

@MainActor
struct LiveLexiconTests {
    @Test func highConfidenceThreeLetterPrefixes() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let model = try FrequencyLanguageModel(contentsOf: root.appendingPathComponent("Data/LanguageModel/LanguageModel.json"))
        let p = AutomaticEditPlanner(model: model)
        for (original, corrected) in [("туу", "nee"), ("ащк", "for"), ("ызу", "spe")] {
            #expect(p.partialWord(original, start: 0, cursor: original.utf16.count, source: .russian, lexicon: SystemLexicon())?.replacement == corrected)
        }
        for original in ["при", "приет", "как", "ник", "пре"] {
            #expect(p.partialWord(original, start: 0, cursor: original.utf16.count, source: .russian, lexicon: SystemLexicon()) == nil)
        }
    }

    @Test
    func reverseEarlyCorrectionWithSystemDictionary() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let model = try FrequencyLanguageModel(contentsOf: root.appendingPathComponent("Data/LanguageModel/LanguageModel.json"))
        let planner = AutomaticEditPlanner(model: model)
        for (original, expected) in [("руддщ", "hello"), ("нщг", "you"), ("рщц", "how"), ("фтв", "and"), ("црфе", "what"), ("ершы", "this"), ("иге", "but")] {
            #expect(planner.partialWord(original, start: 0, cursor: original.utf16.count,
                          source: .russian, lexicon: SystemLexicon())?.replacement == expected)
        }
        let mixed = "хорошее, иге "
        #expect(planner.completedWord(mixed, start: 0, cursor: mixed.utf16.count, source: .russian, lexicon: SystemLexicon())?.replacement == "but")
        for original in ["Ша", "ног", "Будд"] {
            #expect(planner.partialWord(original, start: 0, cursor: original.utf16.count,
                          source: .russian, lexicon: SystemLexicon()) == nil)
        }
    }
    @Test
    func punctuationKeysWithSystemDictionary() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let model = try FrequencyLanguageModel(contentsOf: root.appendingPathComponent("Data/LanguageModel/LanguageModel.json"))
        let planner = AutomaticEditPlanner(model: model)
        for (original, expected) in [("nt,z", "тебя"), ("gjybvf.", "понимаю"), (";bpym", "жизнь"), ("[jhjij", "хорошо"), ("Nt,z", "Тебя"), ("k.,bvjt", "любимое")] {
            #expect(planner.partialWord(original, start: 0, cursor: original.utf16.count, source: .english, lexicon: SystemLexicon())?.replacement == expected)
            let withContext = "I love " + original + " "
            #expect(planner.completedWord(withContext, start: 0, cursor: withContext.utf16.count, source: .english, lexicon: SystemLexicon())?.replacement == expected)
        }
        for original in ["hello,", "hello.world", "mail@example.com", "abc123", "...", "hello,world", "key.value"] {
            #expect(planner.completedWord(original + " ", start: 0, cursor: original.utf16.count + 1, source: .english, lexicon: SystemLexicon()) == nil)
        }
    }

    @Test
    func properNamesKeepOriginalCapitalization() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let model = try FrequencyLanguageModel(contentsOf: root.appendingPathComponent("Data/LanguageModel/LanguageModel.json"))
        let planner = AutomaticEditPlanner(model: model)
        let converter = LayoutConverter()
        for (name, target) in [("Сергей", InputLanguage.russian), ("Александр", .russian), ("Мария", .russian), ("James", .english), ("Alice", .english), ("Morgan", .english)] {
            let wrong = try #require(converter.convert(name, from: target))
            let mixed = (target == .russian ? "my name " : "меня зовут ") + wrong
            #expect(planner.partialWord(mixed, start: 0, cursor: mixed.utf16.count, source: target.opposite, lexicon: SystemLexicon())?.replacement == name)
            #expect(planner.completedWord(mixed + " ", start: 0, cursor: mixed.utf16.count + 1, source: target.opposite, lexicon: SystemLexicon())?.replacement == name)
            #expect(planner.completedWord(name + " ", start: 0, cursor: name.utf16.count + 1, source: target, lexicon: SystemLexicon()) == nil)
        }
        for word in ["HTTP", "ChatGPT", "example.com", "CthutQ", "zzzzzz"] {
            #expect(planner.completedWord(word + " ", start: 0, cursor: word.utf16.count + 1, source: .english, lexicon: SystemLexicon()) == nil)
        }
    }

    @Test
    func mixedSentenceWithNextWordContext() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let model = try FrequencyLanguageModel(contentsOf: root.appendingPathComponent("Data/LanguageModel/LanguageModel.json"))
        let planner = AutomaticEditPlanner(model: model)
        let examples: [(String, InputLanguage, String)] = [
            ("Сергей. Ш am ", .english, "I"),
            ("Сергей. Ш фь ", .russian, "I am"),
            ("программист. Иге ", .russian, "But"),
            ("ghbdtn! ", .english, "привет"),
            ("ghbdtn, ", .english, "привет"),
            (",s ", .english, "бы"),
            (";fh ", .english, "жар"),
            ("руддщ, ", .russian, "hello")
        ]
        for (text, source, expected) in examples {
            #expect(planner.completedWord(text, start: 0, cursor: text.utf16.count,
                                           source: source, lexicon: SystemLexicon())?.replacement == expected)
        }
        for (text, source) in [("Ш ", InputLanguage.russian), ("Ш Java ", .english), ("мистер Иге ", .russian), ("hello, ", .english), ("a.b ", .english)] {
            #expect(planner.completedWord(text, start: 0, cursor: text.utf16.count,
                                           source: source, lexicon: SystemLexicon()) == nil)
        }
        let title = "программист. Иге"
        #expect(planner.partialWord(title, start: 0, cursor: title.utf16.count, source: .russian, lexicon: SystemLexicon())?.replacement == "But")
        let excluded = "Ш am "
        #expect(planner.completedWord(excluded, start: 0, cursor: excluded.utf16.count,
                                       source: .english, lexicon: SystemLexicon(), contextExclusions: ["ш"]) == nil)
    }

}

extension LiveLexiconTests {
    @Test
    func shortMixedTypingAndMissedBoundaries() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let model = try FrequencyLanguageModel(contentsOf: root.appendingPathComponent("Data/LanguageModel/LanguageModel.json"))
        let planner = AutomaticEditPlanner(model: model)
        let lexicon = SystemLexicon()
        func space(_ text: String, _ source: InputLanguage, start: Int = 0,
                   excluding: Set<String> = []) -> ManualEdit? {
            planner.completedWord(text, start: start, cursor: start + text.utf16.count,
                                  source: source, lexicon: lexicon, contextExclusions: excluding)
        }
        let cases: [(String, InputLanguage, String, String)] = [
            ("Рш ", .russian, "Рш", "Hi"), ("рш! ", .russian, "рш", "hi"),
            ("Рш my ", .english, "Рш", "Hi"), ("Рш, my ", .english, "Рш", "Hi"),
            ("Рш my друг ", .russian, "Рш", "Hi"),
            ("Рш ьн ", .russian, "Рш ьн", "Hi my"),
            ("😀 Рш my! ", .english, "Рш", "Hi"),
            ("Yt знаю ", .russian, "Yt", "Не"),
            ("ше ", .russian, "ше", "it"), ("Lf ", .english, "Lf", "Да"),
            ("xnj, ", .english, "xnj", "что"), ("ult ", .english, "ult", "где"),
            ("nen ", .english, "nen", "тут")
        ]
        for (text, source, original, expected) in cases {
            let edit = try #require(space(text, source))
            #expect(edit.original == original)
            #expect(edit.replacement == expected)
            #expect(edit.span.location == (text as NSString).range(of: original).location)
            #expect(edit.span.length == original.utf16.count)
        }
        let opening = try #require(space("Рш my друг ", .russian))
        #expect(!BoundaryTiming.endsAtBoundary(opening.span, cursor: "Рш my друг ".utf16.count))
        for (text, source) in [("Рш ", InputLanguage.russian), ("Рш my ", .english), ("Рш my друг ", .russian)] {
            #expect(planner.completedWord(text, start: 0, cursor: text.utf16.count, source: source,
                                          lexicon: lexicon, undone: opening.span) == nil)
        }
        let remaining = planner.completedWord("Рш ьн ", start: 0, cursor: 6, source: .russian,
                                              lexicon: lexicon, undone: opening.span)
        #expect(remaining?.replacement == "my")
        #expect(remaining?.span == TextSpan(location: 3, length: 2))
        #expect(space(" 😀 Рш my ", .english, start: 9)?.span.location == 13)
        #expect(space("Рш my ", .english, start: 9) == nil)
        #expect(space("Рш my ", .english, excluding: ["рш"]) == nil)
        #expect(space("Yt знаю ", .russian, excluding: ["yt"]) == nil)
        #expect(space("Рш my друг ", .russian, excluding: ["hi"]) == nil)
        for text in ["Рш. my ", "Рш  my ", "Рш\nmy ", "Рш my123 ", "Рш MY ", "Рш foo@bar ", "Ша my ", "РШ my "] {
            #expect(space(text, .english) == nil)
        }
        for text in ["Hi my друг ", "Рш my РФ ", "Рш my  друг ", "Рш my. друг ", "шт my друг ", "привет Рш my друг "] {
            #expect(space(text, .russian) == nil)
        }
        for (text, source, expected) in [("Рш", InputLanguage.russian, "Hi"), ("ьн", .russian, "my"),
                                         ("Yt", .english, "Не"), ("yf", .english, "на")] {
            #expect(planner.partialWord(text, start: 0, cursor: text.utf16.count,
                                        source: source, lexicon: lexicon)?.replacement == expected)
        }
        for (text, source) in [("ше", InputLanguage.russian), ("ещ", .russian), ("еру", .russian),
                               ("ult", .english), ("xnj,", .english), ("dc.", .english), ("gm.", .english)] {
            #expect(planner.partialWord(text, start: 0, cursor: text.utf16.count,
                                        source: source, lexicon: lexicon) == nil)
        }
    }
}


extension LiveLexiconTests {
    @Test
    func ambiguousInterjectionWithEnglishSubject() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let model = try FrequencyLanguageModel(contentsOf: root.appendingPathComponent("Data/LanguageModel/LanguageModel.json"))
        let planner = AutomaticEditPlanner(model: model)
        let lexicon = SystemLexicon()
        func space(_ text: String, _ source: InputLanguage, excluding: Set<String> = [], undone: TextSpan? = nil) -> ManualEdit? {
            planner.completedWord(text + " ", start: 0, cursor: text.utf16.count + 1,
                                  source: source, lexicon: lexicon, contextExclusions: excluding, undone: undone)
        }
        let sha = "\u{0448}\u{0430}"
        let title = "\u{0428}\u{0430}"
        let phrase = "\u{041f}\u{0440}\u{0438}\u{0432}\u{0435}\u{0442} my \u{0434}\u{0440}\u{0443}\u{0433} " + sha + " you"
        let edit = try #require(space(phrase, .english))
        #expect(edit.original == sha && edit.replacement == "if")
        #expect(edit.span.location == (phrase as NSString).range(of: sha).location)
        for subject in ["you", "he", "she", "we", "they", "it"] {
            #expect(space(sha + " " + subject, .english)?.replacement == "if")
        }
        #expect(space(title + " you", .english) == nil)
        let both = sha + " \u{043d}\u{0449}\u{0433}"
        #expect(space(both, .russian)?.replacement == "if you")
        #expect(planner.partialWord(both, start: 0, cursor: both.utf16.count, source: .russian, lexicon: lexicon)?.replacement == "if you")
        for text in [sha, title, title + "!", sha + " \u{0442}\u{0438}\u{0448}\u{0435}"] {
            #expect(space(text, .russian) == nil)
        }
        for text in [sha + ", you", title + "! you", sha + " my", sha + " API", sha + "  you"] {
            #expect(space(text, .english) == nil)
        }
        #expect(space(sha + " you", .english, excluding: [sha]) == nil)
        #expect(space(sha + " you", .english, excluding: ["if"]) == nil)
        #expect(space(phrase, .english, undone: edit.span) == nil)
        #expect(planner.partialWord(sha, start: 0, cursor: sha.utf16.count, source: .russian, lexicon: lexicon) == nil)
    }
}
