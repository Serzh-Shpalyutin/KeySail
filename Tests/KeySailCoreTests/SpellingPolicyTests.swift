import Foundation
import Testing
@testable import KeySailCore

struct SpellingPolicyTests {
    private struct Dictionary: SpellingLexicon {
        var known: Set<String>
        var choices: [String]
        var preferred: String?
        func status(of word: String, in language: InputLanguage) -> WordStatus {
            known.contains(word) ? .known : .unknown
        }
        func suggestions(for word: String, in language: InputLanguage) -> [String] { choices }
        func correction(for word: String, in language: InputLanguage) -> String? { preferred }
    }

    private func planner(pair: String = "abbdef now") throws -> SpellingPlanner {
        let json = #"{"languages":{"en":{"frequency":{"abadef":45,"abbdef":45,"beautiful":50,"now":65},"trigrams":{}}}}"#
        // KSX1 fixture containing one frequent pair.
        var table = Data("KSX1".utf8)
        table.append(contentsOf: [1,0,0,0, 0,0,0,0, UInt8(pair.utf8.count + 1),0,0,0, 15])
        table.append(contentsOf: pair.utf8)
        return SpellingPlanner(model: try FrequencyLanguageModel(data: Data(json.utf8), context: table))
    }

    @Test func boundedSearchAndKeyboard() {
        let index = SpellingIndex(words: ["beautiful", "программа"])
        #expect(index.neighbours(of: "beuatiflu").contains("beautiful"))
        #expect(index.neighbours(of: "праграма").contains("программа"))
        #expect(!index.neighbours(of: "beuxxiflu").contains("beautiful"))
        #expect(SpellingIndex.within(Array("letters"), Array("lters"), edits: 2))
        #expect(!SpellingIndex.within(Array("letters"), Array("lters"), edits: 1))
        #expect(SpellingKeyboard.nearby("д", "л"))
        #expect(SpellingKeyboard.nearby("t", "g"))
        #expect(!SpellingKeyboard.nearby("a", "p"))
        #expect(!SpellingKeyboard.nearby("ё", "е"))
    }

    @Test func doubleEditNeedsEvidence() throws {
        let engine = try planner()
        let input = "Beuatiflu! "
        var dict = Dictionary(known: ["beautiful"], choices: [])
        func result(_ dictionary: Dictionary) -> ManualEdit? {
            engine.completedWord(input, start: 0, cursor: input.utf16.count, source: .english, lexicon: dictionary)
        }
        #expect(result(dict) == nil)
        dict.preferred = "beautiful"
        #expect(result(dict)?.replacement == "Beautiful")
        dict.known.insert("beuatiflu")
        #expect(result(dict) == nil)
    }

    @Test func ambiguousRussianInflectionWaitsForContext() throws {
        let json = #"{"languages":{"ru":{"frequency":{"близким":42,"близкий":50},"trigrams":{}}}}"#
        let engine = SpellingPlanner(model: try FrequencyLanguageModel(data: Data(json.utf8)))
        let dict = Dictionary(known: ["близким","близкий"], choices: ["близким"], preferred: "близким")
        #expect(engine.completedWord("бдизким ", start: 0, cursor: 8, source: .russian, lexicon: dict) == nil)
    }

    @Test func retryOnlyImmediatelyAfterWitnessedSpace() {
        #expect(BoundaryTiming.spellingRetry(anchor: 6, cursor: 9, elapsed: 0.1) == 6...7)
        #expect(BoundaryTiming.spellingRetry(anchor: 6, cursor: 5, elapsed: 0.1) == nil)
        #expect(BoundaryTiming.spellingRetry(anchor: 6, cursor: 10, elapsed: 3.1) == nil)
        #expect(BoundaryTiming.spellingRetry(anchor: 6, cursor: 41, elapsed: 0.1) == nil)
        #expect(BoundaryTiming.spellingRetry(anchor: Int.max, cursor: Int.max, elapsed: 0) == nil)
    }

    @Test func previousSpaceAndTwoSidedContext() throws {
        let engine = try planner()
        let dict = Dictionary(known: ["abadef","abbdef","now"], choices: ["abadef", "abbdef"])
        let text = "🙂 Abxdef now "
        let end = "🙂 Abxdef ".utf16.count
        func previous(_ suffix: String, _ range: ClosedRange<Int>, exclusions: Set<String> = [],
                      undone: TextSpan? = nil) -> ManualEdit? {
            engine.previousWord(suffix, start: 0, cursor: suffix.utf16.count, boundary: range,
                                source: .english, lexicon: dict, exclusions: exclusions, undone: undone)
        }
        #expect(engine.completedWord("Abxdef ", start: 0, cursor: 7, source: .english, lexicon: dict) == nil)
        let correction = try #require(previous(text, (end - 1)...end))
        #expect(correction.replacement == "Abbdef")
        #expect(correction.span == TextSpan(location: 3, length: 6))
        #expect(previous(text, 0...1) == nil)
        #expect(previous(text, end...end, exclusions: ["abxdef"]) == nil)
        #expect(previous(text, end...end, undone: correction.span) == nil)
        #expect(previous("🙂 Abxdef  now ", end...end) == nil)
        #expect(previous("🙂 Abxdef мир ", end...end) == nil)
        #expect(previous("🙂 Abxdef. now ", (end + 1)...(end + 1)) == nil)
        let left = try planner(pair: "now abbdef")
        #expect(left.completedWord("now abxdef ", start: 0, cursor: 11,
                                   source: .english, lexicon: dict)?.replacement == "abbdef")
    }
}
