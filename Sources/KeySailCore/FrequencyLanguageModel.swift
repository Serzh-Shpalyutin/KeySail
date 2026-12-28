import Foundation

/// A small transparent statistical model: normalized word counts and
/// weighted character trigrams. All data is injected; no system APIs or network.
public struct FrequencyLanguageModel: Sendable {
    private struct LanguageData: Decodable, Sendable {
        let frequency: [String: Int]
        let trigrams: [String: Int]
    }
    private struct ModelFile: Decodable {
        let languages: [String: LanguageData]
    }
    private let data: [String: LanguageData]
    private let words: [String: [String]]
    private let contextTable: ContextTable?
    private let written: ContextTable?

    public init(contentsOf url: URL) throws {
        let supplement = url.deletingLastPathComponent().appendingPathComponent("Context.ksx")
        let prose = url.deletingLastPathComponent().appendingPathComponent("Written.ksx")
        try self.init(data: Data(contentsOf: url), context: try? Data(contentsOf: supplement, options: .mappedIfSafe),
                      written: try? Data(contentsOf: prose, options: .mappedIfSafe))
    }

    public init(data: Data, context: Data? = nil, written: Data? = nil) throws {
        self.data = try JSONDecoder().decode(ModelFile.self, from: data).languages
        self.words = self.data.mapValues { $0.frequency.keys.sorted() }
        self.contextTable = context.flatMap(ContextTable.init)
        self.written = written.flatMap(ContextTable.init)
    }

    func pairCount(_ left: String, _ right: String) -> Int {
        contextTable?.occurrences(left.lowercased() + " " + right.lowercased()) ?? 0
    }

    func extendedCount(_ word: String) -> Int {
        guard word.count >= 5, word.allSatisfy(\.isLetter) else { return 0 }
        return contextTable?.occurrences(word.lowercased()) ?? 0
    }

    func extendedPrefix(_ word: String) -> Bool {
        word.count >= 4 && (contextTable?.occurrences(word.lowercased(), prefix: true) ?? 0) > 0
    }

    func shortContinuations(_ prefix: String) -> [String] {
        contextTable?.continuations(prefix) ?? []
    }

    func supportsNoun(original: String, candidate: String) -> Bool {
        candidate.count >= 8 && candidate.last == "а" && original.allSatisfy(\.isLetter)
            && (contextTable?.occurrences("#" + candidate) ?? 0) >= 10
            && !hasWordPrefix(original, in: .english) && !extendedPrefix(original)
            && letterScore(candidate, in: .russian) - letterScore(original, in: .english) >= 25
    }

    private func key(_ language: InputLanguage) -> String { language == .english ? "en" : "ru" }

    public func frequency(_ word: String, in language: InputLanguage) -> Int? {
        data[key(language)]?.frequency[word.lowercased()]
    }

    func writtenCount(_ word: String) -> Int {
        written?.occurrences(word) ?? 0
    }

    func nounEvidence(_ word: String) -> Bool {
        word.count >= 8 && word.last == "а" && (contextTable?.occurrences("#" + word) ?? 0) >= 10
    }

    // Only the spelling planner needs this vocabulary. Keep layout calibration unchanged.
    func spellingWords() -> Set<String> {
        var result = Set<String>()
        for language in data.values {
            for (word, frequency) in language.frequency where frequency >= 32 {
                result.insert(word)
            }
        }
        written?.collect(into: &result, minimum: 3)
        contextTable?.collect(into: &result, minimum: 10, marker: 35) // '#' noun families
        return result
    }

    /// Binary search over sorted lexicon; never materialize every possible prefix.
    public func hasWordPrefix(_ prefix: String, in language: InputLanguage, longerOnly: Bool = false) -> Bool {
        guard let list = words[key(language)], !prefix.isEmpty else { return false }
        let target = prefix.lowercased()
        var low = 0, high = list.count
        while low < high {
            let mid = low + (high - low) / 2
            if list[mid] < target || (longerOnly && list[mid] == target) { low = mid + 1 } else { high = mid }
        }
        return low < list.count && list[low].hasPrefix(target)
    }

    /// High-confidence unfinished word: compare start/interior trigrams,
    /// not an artificial end marker, and require frequent target continuations.
    func supportsLivePrefix(_ original: String, candidate: String, source: InputLanguage) -> Bool {
        let a = original.lowercased(), b = candidate.lowercased()
        guard (3...4).contains(a.count), a.count == b.count,
              a.allSatisfy(\.isLetter), b.allSatisfy(\.isLetter),
              !hasWordPrefix(a, in: source), !extendedPrefix(a),
              let targetWords = words[key(source.opposite)],
              let targetFrequency = data[key(source.opposite)]?.frequency else { return false }
        var low = 0, high = targetWords.count
        while low < high {
            let mid = low + (high - low) / 2
            if targetWords[mid] < b { low = mid + 1 } else { high = mid }
        }
        var best = 0, n = 0
        for word in targetWords[low...] {
            guard word.hasPrefix(b) else { break }
            if word.count > b.count, (targetFrequency[word] ?? 0) >= 38 { n += 1 }
            best = max(best, targetFrequency[word] ?? 0)
        }
        func beginningScore(_ word: String, in language: InputLanguage) -> Double {
            let grams = data[key(language)]?.trigrams ?? [:]
            let chars = Array("^" + word)
            let sum = (0..<(chars.count - 2)).reduce(0) { $0 + (grams[String(chars[$1...$1+2])] ?? -75) }
            return Double(sum) / Double(chars.count - 2)
        }
        return n >= 2 && best >= 50 && beginningScore(b, in: source.opposite) - beginningScore(a, in: source) >= 20
    }

    public func letterScore(_ word: String, in language: InputLanguage) -> Double {
        guard let grams = data[key(language)]?.trigrams else { return -75 }
        let letters = Array("^" + word.lowercased() + "$")
        guard letters.count >= 3 else { return -75 }
        var sum = 0
        for index in 0..<(letters.count - 2) {
            sum += grams[String(letters[index...index + 2])] ?? -75
        }
        return Double(sum) / Double(letters.count - 2)
    }

    /// Capitalized dictionary entries (names, places, surnames) tend to be
    /// much rarer in a general corpus. Preserve a recognized source or source
    /// prefix; otherwise compare the exact target and its letter patterns.
    public func supportsCapitalizedWord(original: String, candidate: String,
                                        source: InputLanguage, early: Bool) -> Bool {
        let a = original.lowercased(), b = candidate.lowercased()
        let target = source.opposite
        guard a.count >= (early ? 4 : 3),
              frequency(a, in: source) == nil,
              !extendedPrefix(a),
              !hasWordPrefix(a, in: source) else { return false }
        let gap = letterScore(b, in: target) - letterScore(a, in: source)
        if let targetFrequency = frequency(b, in: target) {
            return targetFrequency >= (early ? 30 : 26) && gap >= (early ? 12 : 7)
                && Double(targetFrequency - 18) + 0.6 * gap >= (early ? 24 : 18)
        }
        // The system can recognize rare capitalized words absent from the
        // small frequency lexicon; only a completed word may take this path.
        return !early && a.count >= 5 && gap >= 27 && letterScore(b, in: target) >= -20
    }

    /// Short tokens have only two edge trigrams and at most one interior
    /// trigram. Use a separate policy so the evidence needed at a real
    /// boundary is explicit. Frequencies are in tenths of a log10 unit.
    private func supportsShort(_ original: String, _ candidate: String, source: InputLanguage,
                               targetFrequency: Int, contrast: Double, context: Int, early: Bool) -> Bool {
        let sourceFrequency = frequency(original, in: source)
        let margin = targetFrequency - (sourceFrequency ?? 18)
        let evidence = Double(margin) + 0.6 * contrast
        let pair = original.count == 2
        let common = ShortWordPolicy.permits(original: original, replacement: candidate, target: source.opposite)

        if early {
            // An exact hit in a noisy subtitle list need not be the start
            // of a longer word. A real continuation always vetoes early edits.
            guard !hasWordPrefix(original, in: source, longerOnly: true) else { return false }
            if pair {
                guard common, original.allSatisfy(\.isLetter), targetFrequency >= 56,
                      margin >= 13, contrast >= 16, evidence >= 23 else { return false }
                return (sourceFrequency ?? 0) <= 44
            }
            guard sourceFrequency == nil else { return false }
            if targetFrequency >= 65 && contrast >= 6 { return true }
            if targetFrequency >= 58 && contrast >= 10 { return true }
            return targetFrequency >= 42 && contrast >= 15 && evidence >= 39
        }

        // At Space a dominant whole-word reading can outweigh a slightly
        // more plausible letter pattern. Only a verified target can be used.
        if (!pair || common) && original.allSatisfy(\.isLetter),
           targetFrequency >= (context > 0 ? 55 : 60), (sourceFrequency ?? 0) <= 30,
           margin >= (context > 0 ? 25 : 30), contrast >= -8 { return true }
        if sourceFrequency == nil && !hasWordPrefix(original, in: source) {
            if pair {
                if targetFrequency >= 44 && contrast >= 30 { return true }
            } else {
                if targetFrequency >= 34 && contrast >= 24 { return true }
                if targetFrequency >= 40 && contrast >= 14 && evidence >= 32 { return true }
            }
        }
        return targetFrequency >= 48 && margin >= 13 && contrast >= 4 && evidence + Double(context) >= 24
    }

    public func supports(
        original: String, candidate: String, source: InputLanguage,
        previous: String?, early: Bool, following: String? = nil
    ) -> Bool {
        let target = source.opposite
        let a = original.lowercased(), b = candidate.lowercased()
        guard a.count >= 2 else { return false }
        if early && extendedPrefix(a) { return false }
        if source == .english && supportsNoun(original: a, candidate: b) { return true }
        let lettersGap = letterScore(b, in: target) - letterScore(a, in: source)
        var context = 0
        if let neighbour = following ?? previous {
            if frequency(neighbour, in: target) ?? 0 >= 35 { context += 5 }
            if frequency(neighbour, in: source) ?? 0 >= 35 { context -= 5 }
            let count = following == nil ? pairCount(neighbour, b) : pairCount(b, neighbour)
            if count >= 2 { context += count >= 8 ? 8 : 4 }
        }
        // A tail entry is supporting evidence, never a stand-alone dictionary.
        // Require independent spelling, no source match and a large contrast.
        guard let targetFrequency = frequency(b, in: target) else {
            return a.count >= (early ? 6 : 5) && extendedCount(b) >= 10
                && !hasWordPrefix(a, in: source) && extendedCount(a) == 0
                && lettersGap >= (early ? 18 : 13)
        }
        if a.count <= 3 {
            return supportsShort(a, b, source: source, targetFrequency: targetFrequency,
                                 contrast: lettersGap, context: context, early: early)
        }

        let sourceFrequency = frequency(a, in: source)
        let frequencyGap = Double(targetFrequency - (sourceFrequency ?? 18))
        let evidence = frequencyGap + 0.6 * lettersGap
        let four = a.count == 4
        if sourceFrequency == nil && !hasWordPrefix(a, in: source) {
            if targetFrequency >= 27 && lettersGap >= (early ? 15 : 10)
                && evidence + Double(context) >= (early ? 25 : 17) { return true }
            if !early && targetFrequency >= 44 && lettersGap >= 2 { return true }
            let alternativeMinimum = early && four ? 38 : 28
            let alternativeGap: Double = four ? (early ? 20 : 12) : (early ? 23 : 8)
            if targetFrequency >= alternativeMinimum, lettersGap >= alternativeGap,
               evidence >= (early ? 25 : 17) { return true }
            if targetFrequency >= 48, lettersGap >= 4, evidence >= 31 { return true }
        }
        if early && hasWordPrefix(a, in: source) { return false }
        return targetFrequency >= (early ? (four ? 50 : 40) : 30)
            && frequencyGap >= (early ? (four ? 25 : 20) : 13)
            && lettersGap >= (early ? 10 : 4)
            && evidence + Double(context) >= (early ? (four ? 36 : 33) : 20)
    }
}
