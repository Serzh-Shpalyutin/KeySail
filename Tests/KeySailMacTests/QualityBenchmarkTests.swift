import Foundation
import Testing
import KeySailCore
import KeySailMac

/// Deterministic corpus derived from bundled public frequency data. No user text,
/// typing history, telemetry or network access. The same cases are used per build.
@MainActor
struct QualityBenchmarkTests {
    private struct Language: Decodable { let frequency: [String: Int] }
    private struct Corpus: Decodable { let languages: [String: Language] }

    @Test
    func publicCorpusBalancedBenchmark() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Data/LanguageModel/LanguageModel.json"))
        let model = try FrequencyLanguageModel(contentsOf: root.appendingPathComponent("Data/LanguageModel/LanguageModel.json"))
        let corpus = try JSONDecoder().decode(Corpus.self, from: data)
        let planner = AutomaticEditPlanner(model: model)
        let converter = LayoutConverter()
        let lexicon = SystemLexicon()
        for offset in 0...1 {
        for language in InputLanguage.allCases {
            let code = language == .english ? "en" : "ru"
            let frequencies = try #require(corpus.languages[code]?.frequency)
            // Stratify frequency and lengths to avoid a test consisting only
            // of the very easiest words. Lexicographical ordering is stable.
            var words = [String]()
            for bucket in [60...100, 45...59, 30...44] {
                for length in [2...3, 4...5, 6...12] {
                    let eligible = frequencies.filter { bucket.contains($0.value) && length.contains($0.key.count) && converter.convert($0.key, from: language) != nil }
                        .map(\.key).sorted()
                    if !eligible.isEmpty {
                        let step = max(1, eligible.count / 20)
                        words += stride(from: offset == 0 ? 0 : step / 2, to: eligible.count, by: step).prefix(20).map { eligible[$0] }
                    }
                }
            }
            var total = 0, boundary = 0, early = 0, falseFix = 0
            let startTime = ContinuousClock.now
            for word in words {
                guard lexicon.status(of: word, in: language) == .known,
                      let wrong = converter.convert(word, from: language),
                      wrong != word else { continue }
                total += 1
                if planner.completedWord(wrong + " ", start: 0, cursor: wrong.utf16.count + 1,
                    source: language.opposite, lexicon: lexicon)?.replacement == word { boundary += 1 }
                if planner.partialWord(wrong, start: 0, cursor: wrong.utf16.count,
                    source: language.opposite, lexicon: lexicon)?.replacement == word { early += 1 }
                if planner.completedWord(word + " ", start: 0, cursor: word.utf16.count + 1,
                    source: language, lexicon: lexicon) != nil { falseFix += 1 }
            }
            print("QUALITY sample=\(offset) \(code): samples=\(total) boundary=\(boundary) early=\(early) falseFix=\(falseFix) elapsed=\(startTime.duration(to: .now))")
            #expect(total >= 50)
            #expect(falseFix == 0)
            #expect(Double(boundary) / Double(total) >= 0.75)
            #expect(Double(early) / Double(total) >= 0.5)
        }
        }
    }
}
