import Foundation
#if !KEYSAIL_STANDALONE
import Testing
@testable import KeySailCore
#endif

private func check(_ condition: Bool, file: StaticString = #fileID, line: UInt = #line) {
    #if KEYSAIL_STANDALONE
    precondition(condition, "Check failed at \(file):\(line)")
    #else
    #expect(condition)
    #endif
}

private struct FixtureLexicon: Lexicon {
    let en: Set<String>
    let ru: Set<String>
    var unavailable = false
    func status(of word: String, in language: InputLanguage) -> WordStatus {
        if unavailable { return .unavailable }
        return (language == .english ? en : ru).contains(word) ? .known : .unknown
    }
}

struct CorrectionTests {
    let converter = LayoutConverter()
    let engine = CorrectionEngine()
    private let lexicon = FixtureLexicon(en: ["hello", "world", "to", "go", "in", "it", "we", "you", "how", "and", "what", "this", "if"], ru: ["привет", "мир", "да", "не", "как", "что", "на", "шт", "ша", "ног"])

    #if !KEYSAIL_STANDALONE
    @Test
    #endif
    func testBidirectionalAndCase() {
        check(converter.convert("ghbdtn", from: .english) == "привет")
        check(converter.convert("Руддщ", from: .russian) == "Hello")
        check(converter.convert("GHBDTN", from: .english) == "ПРИВЕТ")
        check(converter.convert("nt,z", from: .english) == "тебя")
        check(converter.convert("gjybvf.", from: .english) == "понимаю")
        check(converter.convert(":bpym", from: .english) == "Жизнь")
        check(converter.convert("Жизнь", from: .russian) == ":bpym")
    }
    #if !KEYSAIL_STANDALONE
    @Test
    #endif
    func testUnsupportedCharactersNeverSilentlyChanged() {
        for token in ["hello@example.com", "abc123", "abв", "a-b", "😀", ""] {
            check(converter.convert(token, from: .english) == nil)
        }
    }
    #if !KEYSAIL_STANDALONE
    @Test
    #endif
    func testConservativeCorrection() {
        let decision = engine.evaluate("Ghbdtn", source: .english, lexicon: lexicon)
        check(decision == .replace(Correction(original: "Ghbdtn", replacement: "Привет", source: .english)))
        check(engine.evaluate("руддщ", source: .russian, lexicon: lexicon) == .replace(Correction(original: "руддщ", replacement: "hello", source: .russian)))
    }
    #if !KEYSAIL_STANDALONE
    @Test
    #endif
    func testRecognizedOriginalNeverChanged() {
        check(engine.evaluate("hello", source: .english, lexicon: lexicon) == .keep(.sourceRecognized))
    }
    #if !KEYSAIL_STANDALONE
    @Test
    #endif
    func testUnknownTargetNeverChanged() {
        check(engine.evaluate("qwerty", source: .english, lexicon: lexicon) == .keep(.targetUnrecognized))
    }
    #if !KEYSAIL_STANDALONE
    @Test
    #endif
    func testShortAndCodeTokensSkipped() {
        check(engine.evaluate("abc", source: .english, lexicon: lexicon) == .keep(.shortUncertain))
        check(engine.evaluate("HTTP", source: .english, lexicon: lexicon) == .keep(.acronym))
        check(engine.evaluate("camelCase", source: .english, lexicon: lexicon) == .keep(.mixedCase))
        check(engine.evaluate("abcd123", source: .english, lexicon: lexicon) == .keep(.unsupportedToken))
    }
    #if !KEYSAIL_STANDALONE
    @Test
    #endif
    func testMissingDictionaryAndExclusionFailClosed() {
        check(engine.evaluate("ghbdtn", source: .english, lexicon: lexicon, exclusions: ["привет"]) == .keep(.excluded))
        check(engine.evaluate("ghbdtn", source: .english, lexicon: FixtureLexicon(en: [], ru: [], unavailable: true)) == .keep(.dictionaryUnavailable))
    }
    #if !KEYSAIL_STANDALONE
    @Test
    #endif
    func testManualSelectionAndSpacing() {
        let planner = ManualEditPlanner()
        let edit = planner.selected("Ghbdtn  vbh", span: TextSpan(location: 12, length: 11))
        check(edit?.replacement == "Привет  мир")
        check(edit?.target == .russian)
        check(edit?.replacementSpan == .init(location: 12, length: 11))
    }
    #if !KEYSAIL_STANDALONE
    @Test
    #endif
    func testManualLastWordWithTrailingSpaces() {
        let planner = ManualEditPlanner()
        let edit = planner.preceding("test ghbdtn  ", start: 5, cursor: 18)
        check(edit?.original == "ghbdtn")
        check(edit?.span == .init(location: 10, length: 6))
        check(edit?.replacement == "привет")
        check(planner.preceding("руддщ", start: 0, cursor: 5)?.replacement == "hello")
    }
    #if !KEYSAIL_STANDALONE
    @Test
    #endif
    func testManualRefusesPartialAndUnsupportedContext() {
        let planner = ManualEditPlanner()
        check(planner.preceding("ghbdtn", start: 20, cursor: 26) == nil)
        check(planner.preceding("abc123 ", start: 0, cursor: 7) == nil)
        check(planner.preceding("mail@ghbdtn", start: 0, cursor: 11) == nil)
        check(planner.selected("hello мир", span: .init(location: 0, length: 9)) == nil)
        check(planner.selected("ghbdtn", span: .init(location: 0, length: 5)) == nil)
        check(planner.selected("ghbdtn", span: .init(location: -1, length: 6)) == nil)
    }
    #if !KEYSAIL_STANDALONE
    @Test
    #endif
    func testBoundaryTimingWithOverlappingKeypresses() {
        check(BoundaryTiming.state(anchor: 6, cursor: 6, endsInSpace: false) == .waiting)
        check(BoundaryTiming.state(anchor: 6, cursor: 6, endsInSpace: true) == .ready)
        check(BoundaryTiming.state(anchor: 6, cursor: 7, endsInSpace: true) == .ready)
        check(BoundaryTiming.state(anchor: 6, cursor: 7, endsInSpace: false) == .discard)
        check(BoundaryTiming.state(anchor: 6, cursor: 8, endsInSpace: false) == .discard)
        check(BoundaryTiming.state(anchor: 6, cursor: 3, endsInSpace: true) == .discard)
        let word = TextSpan(location: 7, length: 2)
        check(BoundaryTiming.endsAtBoundary(word, cursor: 10))
        check(BoundaryTiming.endsAtBoundary(word, cursor: 11))
        check(!BoundaryTiming.endsAtBoundary(word, cursor: 13))
        check(BoundaryTiming.overlapsUndo(word, undone: word))
        check(BoundaryTiming.overlapsUndo(.init(location: 7, length: 5), undone: word))
        check(!BoundaryTiming.overlapsUndo(.init(location: 10, length: 2), undone: word))
    }
    #if !KEYSAIL_STANDALONE
    @Test
    #endif
    func testAutomaticSpaceBoundary() {
        let planner = AutomaticEditPlanner()
        let edit = planner.completedWord("ghbdtn ", start: 0, cursor: 7, source: .english, lexicon: lexicon)
        check(edit?.replacement == "привет")
        check(edit?.span == .init(location: 0, length: 6))
        check(planner.completedWord("руддщ ", start: 0, cursor: 6, source: .russian, lexicon: lexicon)?.replacement == "hello")
    }
    #if !KEYSAIL_STANDALONE
    @Test
    #endif
    func testAutomaticNeverGuesses() {
        let planner = AutomaticEditPlanner()
        for token in ["ghbdtn", "ghbdtn  ", "ghbdtn\t", "ghbdtn, ", "ghbdtn123 ", "GHBDTN ", "GhbDtn ", "hello ", "a ", "qwerty "] {
            check(planner.completedWord(token, start: 0, cursor: token.utf16.count, source: .english, lexicon: lexicon) == nil)
        }
        check(planner.completedWord("ghbdtn ", start: 5, cursor: 12, source: .english, lexicon: lexicon) == nil)
        check(planner.completedWord("ghbdtn ", start: 0, cursor: 7, source: .russian, lexicon: lexicon) == nil)
        check(planner.completedWord("ghbdtn ", start: 0, cursor: 7, source: .english, lexicon: lexicon, exclusions: ["привет"]) == nil)
        check(planner.completedWord("ghbdtn ", start: 0, cursor: 7, source: .english, lexicon: FixtureLexicon(en: [], ru: [], unavailable: true)) == nil)
    }
    #if !KEYSAIL_STANDALONE
    @Test
    #endif
    func testCommonShortWords() {
        let planner = AutomaticEditPlanner()
        for (original, corrected) in [("lf", "да"), ("yt", "не"), ("rfr", "как"), ("xnj", "что"), ("vbh", "мир"), ("yf", "на")] {
            check(planner.completedWord(original + " ", start: 0, cursor: original.utf16.count + 1,
                                        source: .english, lexicon: lexicon)?.replacement == corrected)
        }
        check(planner.completedWord("ещ ", start: 0, cursor: 3, source: .russian, lexicon: lexicon)?.replacement == "to")
        // "шт" is a real Russian abbreviation, so keep it even though it maps to "in".
        check(planner.completedWord("шт ", start: 0, cursor: 3, source: .russian, lexicon: lexicon) == nil)
        check(planner.completedWord("LF ", start: 0, cursor: 3, source: .english, lexicon: lexicon) == nil)
        check(planner.completedWord("go ", start: 0, cursor: 3, source: .english, lexicon: lexicon) == nil)
        check(engine.evaluate("lf", source: .english, lexicon: lexicon, exclusions: ["да"]) == .keep(.excluded))
    }
    #if !KEYSAIL_STANDALONE
    @Test
    #endif
    func testOneLetterRequiresTargetContext() {
        let planner = AutomaticEditPlanner()
        check(planner.completedWord("z ", start: 0, cursor: 2, source: .english, lexicon: lexicon) == nil)
        check(planner.completedWord("привет z ", start: 0, cursor: 9, source: .english, lexicon: lexicon)?.replacement == "я")
        check(planner.completedWord("hello z ", start: 0, cursor: 8, source: .english, lexicon: lexicon) == nil)
        check(planner.completedWord("hello ф ", start: 0, cursor: 8, source: .russian, lexicon: lexicon)?.replacement == "a")
        check(planner.completedWord("привет Z ", start: 0, cursor: 9, source: .english, lexicon: lexicon) == nil)
        check(planner.completedWord("привет z ", start: 5, cursor: 14, source: .english, lexicon: lexicon) == nil)
    }
    #if !KEYSAIL_STANDALONE
    @Test
    #endif
    func testRealFrequencyDataAndEarlyThreshold() throws {
        let root = URL(fileURLWithPath: #filePath, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath)).standardizedFileURL.deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Data/LanguageModel/LanguageModel.json")
        let model = try FrequencyLanguageModel(contentsOf: url)
        let planner = AutomaticEditPlanner(model: model)
        check(model.frequency("привет", in: .russian) != nil)
        check(model.frequency("hello", in: .english) != nil)
        check(model.hasWordPrefix("hel", in: .english))
        check(model.hasWordPrefix("рш", in: .russian))
        check(!model.hasWordPrefix("рш", in: .russian, longerOnly: true))
        check(model.hasWordPrefix("ше", in: .russian, longerOnly: true))
        let pairs = FixtureLexicon(en: ["hi", "my", "it", "go"], ru: ["Рш", "Ше", "пщ"])
        check(planner.partialWord("Рш", start: 0, cursor: 2, source: .russian, lexicon: pairs)?.replacement == "Hi")
        check(planner.partialWord("Ше", start: 0, cursor: 2, source: .russian, lexicon: pairs) == nil)
        check(planner.completedWord("Ше ", start: 0, cursor: 3, source: .russian, lexicon: pairs)?.replacement == "It")
        check(planner.completedWord("пщ ", start: 0, cursor: 3, source: .russian, lexicon: pairs) == nil)
        check(planner.completedWord("пщ my ", start: 0, cursor: 6, source: .english, lexicon: pairs) == nil)
        check(planner.completedWord("Рш my ", start: 0, cursor: 6, source: .english, lexicon: pairs)?.replacement == "Hi")
        check(planner.completedWord("Рш my ", start: 0, cursor: 6, source: .english,
                                    lexicon: FixtureLexicon(en: [], ru: [], unavailable: true)) == nil)
        check(planner.partialWord("Рш", start: 0, cursor: 2, source: .russian, lexicon: pairs, exclusions: ["рш"]) == nil)
        check(planner.completedWord("Рш ", start: 0, cursor: 3, source: .russian, lexicon: pairs, exclusions: ["hi"]) == nil)
        check(planner.completedWord("Рш ", start: 0, cursor: 3, source: .russian, lexicon: lexicon) == nil)
        check(planner.completedWord("Рш my ", start: 0, cursor: 6, source: .english,
                                    lexicon: FixtureLexicon(en: ["hi"], ru: [])) == nil)
        check(planner.completedWord("слово Рш ", start: 0, cursor: 9, source: .russian, lexicon: pairs) == nil)
        check(planner.completedWord("hello, Рш ", start: 0, cursor: 10, source: .russian, lexicon: pairs)?.replacement == "Hi")
        check(model.letterScore("привет", in: .russian) > model.letterScore("ghbdtn", in: .english))
        check(planner.partialWord("ghbdtn", start: 0, cursor: 6, source: .english,
                                  lexicon: lexicon)?.replacement == "привет")
        check(planner.partialWord("руддщ", start: 0, cursor: 5, source: .russian,
                                  lexicon: lexicon)?.replacement == "hello")
        for (original, corrected) in [("нщг", "you"), ("рщц", "how"), ("фтв", "and"), ("црфе", "what"), ("ершы", "this")] {
            check(planner.partialWord(original, start: 0, cursor: original.utf16.count, source: .russian,
                                      lexicon: lexicon)?.replacement == corrected)
        }
        // Keep real Russian words and unknown/ambiguous targets intact.
        for original in ["Ша", "ног", "Будд", "еру", "ещ", "руд"] {
            check(planner.partialWord(original, start: 0, cursor: original.utf16.count, source: .russian,
                                      lexicon: lexicon) == nil)
        }
        check(planner.partialWord("ghb", start: 0, cursor: 3, source: .english,
                                  lexicon: lexicon) == nil)
        check(planner.partialWord("ghbdtn", start: 0, cursor: 6, source: .english,
                                  lexicon: lexicon, exclusions: ["ghbdtn"]) == nil)
        check(planner.partialWord("hello", start: 0, cursor: 5, source: .english,
                                  lexicon: lexicon) == nil)
        for (original, corrected) in [("lf", "да"), ("yt", "не"), ("rfr", "как"), ("xnj", "что"), ("vbh", "мир"), ("yf", "на")] {
            check(planner.completedWord(original + " ", start: 0, cursor: original.utf16.count + 1,
                                        source: .english, lexicon: lexicon)?.replacement == corrected)
        }
    }
}

#if KEYSAIL_STANDALONE
@main
struct StandaloneChecks {
    static func main() throws {
        let suite = CorrectionTests()
        suite.testBidirectionalAndCase()
        suite.testUnsupportedCharactersNeverSilentlyChanged()
        suite.testConservativeCorrection()
        suite.testRecognizedOriginalNeverChanged()
        suite.testUnknownTargetNeverChanged()
        suite.testShortAndCodeTokensSkipped()
        suite.testMissingDictionaryAndExclusionFailClosed()
        suite.testManualSelectionAndSpacing()
        suite.testManualLastWordWithTrailingSpaces()
        suite.testManualRefusesPartialAndUnsupportedContext()
        suite.testBoundaryTimingWithOverlappingKeypresses()
        suite.testAutomaticSpaceBoundary()
        suite.testAutomaticNeverGuesses()
        suite.testCommonShortWords()
        suite.testOneLetterRequiresTargetContext()
        try suite.testRealFrequencyDataAndEarlyThreshold()
        print("KeySailCore: 16/16 checks passed")
    }
}
#endif
