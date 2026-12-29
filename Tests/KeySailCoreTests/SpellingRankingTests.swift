import Foundation
import Testing

@testable import KeySailCore

/// Fixed responses for the same synthetic typos used by the live AppKit benchmark.
/// Neither order nor agreement between two calls to one provider is independent evidence.
struct SpellingRankingTests {
    private struct Responses: SpellingLexicon {
        let known: Set<String>
        let guesses: [String]
        let correction: String?
        func status(of word: String, in language: InputLanguage) -> WordStatus {
            known.contains(word) ? .known : .unknown
        }
        func suggestions(for word: String, in language: InputLanguage) -> [String] { guesses }
        func correction(for word: String, in language: InputLanguage) -> String? { correction }
    }

    private static let planner: SpellingPlanner? = {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        guard
            let model = try? FrequencyLanguageModel(
                contentsOf: root.appendingPathComponent("Data/LanguageModel/LanguageModel.json"))
        else { return nil }
        return SpellingPlanner(model: model)
    }()

    private func fix(_ word: String, _ guesses: [String], _ native: String?, known: Set<String>? = nil) throws
        -> String?
    {
        let planner = try #require(Self.planner)
        return planner.completedWord(
            word + " ", start: 0, cursor: word.utf16.count + 1,
            source: .russian, lexicon: Responses(known: known ?? Set(guesses), guesses: guesses, correction: native))?
            .replacement
    }

    @Test func missingNativeCorrectionCannotPromoteFartherWord() throws {
        for typo in ["офография", "офрография"] {
            let options = ["орфография", "орография"]
            let known: Set<String> = ["орфография", "орография", "фотография"]
            #expect(try fix(typo, [], nil, known: known) == nil)
            #expect(try fix(typo, options, nil, known: known) == nil)
            #expect(try fix(typo, options, "орфография", known: known) == "орфография")
        }
    }

    @Test func missingApprovalDoesNotRelaxEligibility() throws {
        let options = ["пресет", "прервет", "ревет", "преет", "привет"]
        #expect(try fix("превет", options, nil) == nil)
        #expect(try fix("превет", options, "привет") == "привет")
        #expect(try fix("сдеоайтз", [], nil, known: ["сделайте"]) == "сделайте")
    }

    @Test func conflictingSystemRankCannotOverrideStrongerSingleEdit() throws {
        for (typo, intended, rival) in [
            ("неедля", "неделя", "немедля"), ("наало", "начало", "нагло"),
            ("друуг", "друг", "другу"), ("поимать", "понимать", "поймать"),
            ("расвет", "рассвет", "расцвет"), ("большше", "больше", "большие"),
            ("работающй", "работающий", "работающей"),
            ("вопос", "вопрос", "волос"), ("сделаь", "сделать", "сделал"),
            ("окрыть", "открыть", "скрыть"), ("мзыка", "музыка", "языка"),
            ("получиь", "получить", "получил"), ("получихь", "получить", "получишь"),
            ("работающлй", "работающий", "работающей"), ("болье", "больше", "более"),
            ("русскй", "русский", "русской"), ("всега", "всегда", "всего"),
        ] {
            #expect(try fix(typo, [rival, intended], rival) == nil, "\(typo) -> \(rival)")
            #expect(try fix(typo, [rival], rival) == nil, "\(typo) -> \(rival)")
            #expect(try fix(typo, [intended, rival], intended) == intended, "\(typo) -> \(intended)")
        }
    }
}
