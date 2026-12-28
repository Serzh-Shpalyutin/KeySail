import Foundation
import Testing
import KeySailCore
import KeySailMac

/// Complete suffixes, as seen by the planner. No keystroke capture or AX.
@MainActor
struct MixedTypingTests {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    private let converter = LayoutConverter()
    private let lexicon = SystemLexicon()

    private func makePlanner() throws -> AutomaticEditPlanner {
        let url = root.appendingPathComponent("Data/LanguageModel/LanguageModel.json")
        return AutomaticEditPlanner(model: try FrequencyLanguageModel(contentsOf: url))
    }

    @Test(arguments: ["pairs", "unseen"])
    func missedSpacesAndDeliberateSwitches(sample: String) throws {
        let planner = try makePlanner()
        let lines = try String(contentsOf: root.appendingPathComponent("Data/Evaluation/\(sample).txt"), encoding: .utf8)
        func apply(_ body: String, _ source: InputLanguage, early: Bool = false) -> String {
            let decision = early
                ? planner.partialWord(body, start: 0, cursor: body.utf16.count, source: source, lexicon: lexicon)
                : planner.completedWord(body + " ", start: 0, cursor: body.utf16.count + 1, source: source, lexicon: lexicon)
            guard let edit = decision else { return body }
            guard let range = Range(NSRange(location: edit.span.location, length: edit.span.length), in: body),
                  body[range] == edit.original else { Issue.record("Invalid edit range"); return body }
            return body.replacingCharacters(in: range, with: edit.replacement)
        }
        for language in InputLanguage.allCases {
            let code = language == .english ? "en" : "ru"
            let mixed = language == .english ? "друг" : "friend"
            var first = 0, last = 0, both = 0, rapid = 0, controls = 0, count = 0
            for line in lines.split(separator: "\n") where line.hasPrefix(code + " ") {
                let parts = line.split(separator: " ").map(String.init)
                let a = parts[1] == "i" ? "I" : parts[1], b = parts[2] == "i" ? "I" : parts[2]
                let wrongA = try #require(converter.convert(a, from: language))
                let wrongB = try #require(converter.convert(b, from: language))
                let phrase = a + " " + b
                if apply(wrongA + " " + b, language) == phrase { first += 1 }
                if apply(a + " " + wrongB, language.opposite) == phrase { last += 1 }
                if apply(wrongA + " " + wrongB, language.opposite) == phrase { both += 1 }
                if apply(wrongA + " " + wrongB, language.opposite, early: true) == phrase { rapid += 1 }
                if apply(phrase, language) != phrase { controls += 1 }
                if apply(phrase, language, early: true) != phrase { controls += 1 }
                if apply(mixed + " " + b, language, early: true) != mixed + " " + b { controls += 1 }
                if apply(a + " " + mixed, language.opposite, early: true) != a + " " + mixed { controls += 1 }
                if apply(a + " " + mixed, language.opposite) != a + " " + mixed { controls += 1 }
                if apply(mixed + " " + b, language) != mixed + " " + b { controls += 1 }
                count += 1
            }
            print("PAIR \(sample) \(code) n=\(count) first=\(first) last=\(last) both=\(both) rapid=\(rapid) false=\(controls)/\(6 * count)")
            #expect(count == (sample == "pairs" ? 240 : 120))
            if sample == "pairs" {
                #expect(first >= 170)
                #expect(last >= 225)
                #expect(both >= 185)
                #expect(rapid >= 170)
            } else {
                #expect(last >= 100)
                #expect(both >= 75)
            }
            #expect(controls == 0)
        }
    }

    @Test
    func practicalTyping() throws {
        let planner = try makePlanner()
        let samples: [(InputLanguage, String)] = [
            (.english, "hello friend please thanks meeting tomorrow message morning project laptop computer screenshot browser keyboard language account schedule download ticket delivery invoice programming developer design review software beautiful evening Michael Anna David Robert Daniel Emily London Chicago"),
            (.russian, "привет друг пожалуйста спасибо завтра встреча сообщение работа проект ноутбук компьютер браузер клавиатура раскладка переключение язык исправление автозамена приложение настройки разработчик программист дизайнер заказ доставка оплата красиво удобно сегодня вечером Александр Сергей Мария Наталья Дмитрий Москва")
        ]
        for (target, list) in samples {
            var simple = 0, early = 0, punctuation = 0, falseFix = 0, n = 0
            for part in list.split(separator: " ") {
                let word = String(part)
                let wrong = try #require(converter.convert(word, from: target))
                func complete(_ text: String, _ source: InputLanguage) -> ManualEdit? {
                    planner.completedWord(text + " ", start: 0, cursor: text.utf16.count + 1, source: source, lexicon: lexicon)
                }
                if complete(wrong, target.opposite)?.replacement == word { simple += 1 }
                if planner.partialWord(wrong, start: 0, cursor: wrong.utf16.count,
                                       source: target.opposite, lexicon: lexicon)?.replacement == word { early += 1 }
                for (left, right) in [("", ","), ("", "?!"), ("«", "»"), ("(", "),"), ("", "…")] {
                    if let edit = complete(left + wrong + right, target.opposite), edit.original == wrong,
                       edit.replacement == word, edit.span.location == left.utf16.count { punctuation += 1 }
                    if complete(left + word + right, target) != nil { falseFix += 1 }
                }
                if complete(word, target) != nil { falseFix += 1 }
                n += 1
            }
            #expect(simple >= 35)
            #expect(early >= 33)
            #expect(punctuation >= 175)
            #expect(falseFix == 0)
            print("WORK \(target) n=\(n) space=\(simple) early=\(early) marks=\(punctuation)/\(5*n) false=\(falseFix)/\(6*n)")
        }
    }

    @Test
    func lessFrequentForms() throws {
        let planner = try makePlanner()
        let lines = try String(contentsOf: root.appendingPathComponent("Data/Evaluation/tail.txt"), encoding: .utf8)
        for language in InputLanguage.allCases {
            let code = language == .english ? "en" : "ru"
            var n = 0, space = 0, early = 0, falseFix = 0
            for line in lines.split(separator: "\n") where line.hasPrefix(code + " ") {
                let word = String(line.dropFirst(3))
                guard lexicon.status(of: word, in: language) == .known else { continue }
                let wrong = try #require(converter.convert(word, from: language))
                n += 1
                if planner.completedWord(wrong + " ", start: 0, cursor: wrong.utf16.count + 1,
                                         source: language.opposite, lexicon: lexicon)?.replacement == word { space += 1 }
                if planner.partialWord(wrong, start: 0, cursor: wrong.utf16.count,
                                       source: language.opposite, lexicon: lexicon)?.replacement == word { early += 1 }
                if planner.completedWord(word + " ", start: 0, cursor: word.utf16.count + 1,
                                         source: language, lexicon: lexicon) != nil { falseFix += 1 }
                for length in 2...word.count {
                    if planner.partialWord(String(word.prefix(length)), start: 0, cursor: length,
                                           source: language, lexicon: lexicon) != nil { falseFix += 1 }
                }
            }
            #expect(n >= 100)
            #expect(space * 100 >= 95 * n)
            #expect(early * 100 >= 85 * n)
            #expect(falseFix == 0)
            print("TAIL \(language) n=\(n) space=\(space) early=\(early) false=\(falseFix)")
        }
    }

    @Test
    func extraPrefixes() throws {
        let planner = try makePlanner()
        let lines = try String(contentsOf: root.appendingPathComponent("Data/Evaluation/continuations.txt"), encoding: .utf8)
        var controls = 0, hits = 0
        for line in lines.split(separator: "\n") {
            let parts = line.split(separator: " ").map(String.init)
            let language: InputLanguage = parts[0] == "en" ? .english : .russian
            let prefix = parts[1]
            guard parts.dropFirst(2).contains(where: { lexicon.status(of: $0, in: language) == .known }) else { continue }
            controls += 1
            if planner.partialWord(prefix, start: 0, cursor: prefix.utf16.count, source: language, lexicon: lexicon) != nil {
                hits += 1
            }
        }
        #expect(controls > 0)
        #expect(hits == 0)
        print("CHECK \(hits)/\(controls)")
    }
}

extension MixedTypingTests {
    @Test
    func initialRussianPunctuationKeyWords() throws {
        let planner = try makePlanner()
        for word in ["хотя", "хочу", "хорошо", "хлеб", "хватит"] {
            let wrong = try #require(converter.convert(word, from: .russian))
            let edit = planner.completedWord(wrong + " ", start: 0, cursor: wrong.utf16.count + 1, source: .english, lexicon: lexicon)
            let early = planner.partialWord(wrong, start: 0, cursor: wrong.utf16.count, source: .english, lexicon: lexicon)
            #expect(edit?.replacement == word)
            #expect(early?.replacement == word)
        }
        for literal in ["[hello", "[test", "[link]", "[]", "[a", "[jnz]", "[http://example.org]"] {
            #expect(planner.completedWord(literal + " ", start: 0, cursor: literal.utf16.count + 1, source: .english, lexicon: lexicon) == nil)
        }
    }

    @Test
    func contextualEditsRespectBoundaries() throws {
        let planner = try makePlanner()
        func early(_ text: String, _ source: InputLanguage, excluded: Set<String> = [],
                   undone: TextSpan? = nil) -> ManualEdit? {
            planner.partialWord(text, start: 0, cursor: text.utf16.count, source: source,
                                lexicon: lexicon, exclusions: excluded, undone: undone)
        }
        func space(_ text: String, _ source: InputLanguage) -> ManualEdit? {
            planner.completedWord(text + " ", start: 0, cursor: text.utf16.count + 1,
                                  source: source, lexicon: lexicon)
        }
        #expect(early("руддщ цщкдв", .russian)?.replacement == "hello world")
        #expect(early("ghbdtn vbh", .english)?.replacement == "привет мир")
        #expect(early("руддщ цщкдв", .russian, excluded: ["руддщ"])?.replacement == "world")
        #expect(early("руддщ цщкдв", .russian, undone: .init(location: 0, length: 5))?.replacement == "world")
        #expect(early("руддщ цщкдв", .russian, undone: .init(location: 6, length: 5)) == nil)
        #expect(early("Рш", .russian, excluded: ["ршслово"]) == nil)
        #expect(early("сге", .russian) == nil)
        #expect(early("фы", .russian) == nil)
        #expect(space("сге", .russian)?.replacement == "cut")
        #expect(space("фы", .russian)?.replacement == "as")
        #expect(space("цу are", .english)?.replacement == "we")
        #expect(space("цу friend", .english) == nil)
        #expect(space("ф friend", .english)?.replacement == "a")
        #expect(space("hello world", .english) == nil)
        #expect(space("автозамена", .russian) == nil)
        #expect(space("руддщ friend", .english)?.replacement == "hello")
        #expect(space("ghbdtn  мир", .russian) == nil)
        #expect(space("ghbdtn\nмир", .russian) == nil)
        #expect(space("руддщ 123", .english) == nil)
        #expect(space("руддщ HTTP", .english) == nil)
        for text in ["GHBDTN!", "git", "https://ghbdtn.com", "user@ghbdtn.ru", "x=ghbdtn", "app.dev",
                     "ghbdtn.ru", "foo(ghbdtn)", "id42", "API", "abc.DEF", "test.swift", "«ghbdtn",
                     "ghbdtn»", "HelloМир", "ghbdtn.world", "Телеграм API"] {
            #expect(space(text, .english) == nil)
        }
        let text = "😀 «ghbdtn!»"
        let edit = try #require(space(text, .english))
        #expect(edit.span == TextSpan(location: 4, length: 6))
        #expect(edit.replacement == "привет")
        #expect(BoundaryTiming.endsAtBoundary(edit.span, cursor: text.utf16.count + 1, suffix: text + " "))
        #expect(!BoundaryTiming.endsAtBoundary(edit.span, cursor: 14, suffix: " my "))
    }
}
