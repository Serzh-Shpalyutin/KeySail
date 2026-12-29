import Foundation

/// Suggestions stay local and are supplied only for a complete word.
public protocol SpellingLexicon: Lexicon {
    func suggestions(for word: String, in language: InputLanguage) -> [String]
    func correction(for word: String, in language: InputLanguage) -> String?
}

public extension SpellingLexicon {
    func correction(for word: String, in language: InputLanguage) -> String? { nil }
}

/// Precision-first, same-language correction. This never changes the layout,
/// rewrites a sentence or predicts an unfinished word.
public struct SpellingPlanner: Sendable {
    private let model: FrequencyLanguageModel?
    private let index: SpellingIndex
    public init(model: FrequencyLanguageModel? = nil) {
        self.model = model
        index = SpellingIndex(words: model?.spellingWords() ?? [])
    }

    enum Typo: Int {
        case substitution = 0, insertionDeletion = 3, repeatedLetter = 6, transposition = 8
    }

    /// Bounded Damerau distance 1: a single substitution, insertion,
    /// deletion or adjacent transposition. Equal words do not qualify.
    static func oneEdit(_ from: String, _ to: String) -> Typo? {
        let a = Array(from), b = Array(to)
        if a.count == b.count {
            let mismatch = a.indices.filter { a[$0] != b[$0] }
            if mismatch.count == 1 { return .substitution }
            if mismatch.count == 2, mismatch[1] == mismatch[0] + 1,
               a[mismatch[0]] == b[mismatch[1]], a[mismatch[1]] == b[mismatch[0]] {
                return .transposition
            }
            return nil
        }
        let longer = a.count > b.count ? a : b
        let shorter = a.count > b.count ? b : a
        guard longer.count == shorter.count + 1 else { return nil }
        var index = 0
        while index < shorter.count && longer[index] == shorter[index] { index += 1 }
        guard Array(longer.dropFirst(index + 1)) == Array(shorter.dropFirst(index)) else { return nil }
        let repeated = (index > 0 && longer[index] == longer[index - 1])
            || (index + 1 < longer.count && longer[index] == longer[index + 1])
        return repeated ? .repeatedLetter : .insertionDeletion
    }

    public func completedWord(_ suffix: String, start: Int, cursor: Int,
                              source: InputLanguage, lexicon: some SpellingLexicon,
                              exclusions: Set<String> = [], undone: TextSpan? = nil) -> ManualEdit? {
        plan(suffix, start: start, cursor: cursor, source: source, lexicon: lexicon,
             exclusions: exclusions, undone: undone, following: nil)
    }

    /// Revisit at most one witnessed Space, never an arbitrary earlier token.
    /// The caller validates the field, timing and full suffix again before writing.
    public func previousWord(_ suffix: String, start: Int, cursor: Int, boundary: ClosedRange<Int>,
                             source: InputLanguage, lexicon: some SpellingLexicon,
                             exclusions: Set<String> = [], undone: TextSpan? = nil) -> ManualEdit? {
        guard start >= 0, cursor >= start, cursor - start == suffix.utf16.count,
              suffix.utf16.count <= ManualEditPlanner.lookBehind, suffix.last == " ",
              let split = suffix.dropLast().lastIndex(of: " ") else { return nil }
        let prefix = String(suffix[...split])
        let end = start + prefix.utf16.count
        let next = String(suffix[suffix.index(after: split)...].dropLast())
        guard boundary.contains(end), (2...32).contains(next.count),
              next.dropFirst().allSatisfy(\.isLowercase), !exclusions.contains(next.lowercased()),
              UserDictionaryEntry(next, kind: .word)?.language == source,
              lexicon.status(of: next.lowercased(), in: source) == .known else { return nil }
        return plan(prefix, start: start, cursor: end, source: source, lexicon: lexicon,
                    exclusions: exclusions, undone: undone, following: next.lowercased())
    }

    private func plan(_ suffix: String, start: Int, cursor: Int, source: InputLanguage,
                      lexicon: some SpellingLexicon, exclusions: Set<String>, undone: TextSpan?,
                      following: String?) -> ManualEdit? {
        guard start >= 0, cursor >= start, cursor - start == suffix.utf16.count,
              suffix.utf16.count <= ManualEditPlanner.lookBehind,
              suffix.last == " ", let last = suffix.dropLast().last, !last.isWhitespace,
              let raw = suffix.dropLast().split(whereSeparator: \.isWhitespace).last else { return nil }
        let token = String(raw)
        guard !exclusions.contains(token.lowercased()) else { return nil }
        let location = cursor - 1 - token.utf16.count
        guard location > start || start == 0 else { return nil }

        // Peel only outer punctuation. No URLs, code, hyphenated words,
        // contractions, digits, mixed alphabet or arbitrary symbols.
        var body = raw
        var position = location
        while let c = body.first, "«“\"(".contains(c) {
            position += String(c).utf16.count
            body = body.dropFirst()
        }
        while let c = body.last, ".,!?;:…»”\")".contains(c) { body = body.dropLast() }
        let original = String(body)
        let lower = original.lowercased()
        guard (3...32).contains(original.count),
              let entry = UserDictionaryEntry(original, kind: .word), entry.language == source,
              !original.allSatisfy(\.isUppercase),
              original.dropFirst().allSatisfy(\.isLowercase),
              !ShortWordPolicy.protected(lower),
              !exclusions.contains(lower), !lexicon.isCustomWord(lower, in: source) else { return nil }
        let span = TextSpan(location: position, length: original.utf16.count)
        if let undone, BoundaryTiming.overlapsUndo(span, undone: undone) { return nil }
        let sourceFrequency = model?.frequency(lower, in: source) ?? 0
        guard sourceFrequency < 36 else { return nil }
        let extended = model?.extendedCount(lower) ?? 0
        let writtenSource = model?.writtenCount(lower) ?? 0
        guard writtenSource < 2,
              !(model?.nounEvidence(lower) == true && writtenSource > 0) else { return nil }
        let status = lexicon.status(of: lower, in: source)
        guard status != .unavailable else { return nil }
        if status == .known {
            guard lower.count >= 7, sourceFrequency == 0, extended == 0, writtenSource == 0 else { return nil }
        }
        if let opposite = LayoutConverter().convert(lower, from: source),
           opposite.allSatisfy(\.isLetter),
           lexicon.status(of: opposite, in: source.opposite) == .known { return nil }

        let title = lower.prefix(1).uppercased() + lower.dropFirst()
        let titleKnown = lexicon.status(of: title, in: source) == .known
        let system = lexicon.suggestions(for: original, in: source).prefix(16).map { $0.lowercased() }
        if titleKnown && system.contains(lower) { return nil }
        if status == .known && Set(system).count != 1 { return nil }
        let attested = extended > 0 || sourceFrequency > 0 || writtenSource > 0
        // An attested input needs one of the first two suggestions plus confirmation.
        // Avoid a second AppKit call and distance-two search when that is impossible.
        if attested && !system.prefix(2).contains(where: {
            lexicon.isCustomWord($0, in: source) ||
                ((model?.frequency($0, in: source) ?? 0) >= 32 && Self.oneEdit(lower, $0) != nil)
        }) { return nil }
        let native = lexicon.correction(for: lower, in: source)?.lowercased()
        let before = suffix.dropLast(token.count + 1)
        let preceding = before.last == " " && token.first?.isLetter == true
            ? before.dropLast().split(separator: " ", omittingEmptySubsequences: false).last?.lowercased() : nil
        let followingWord = token.last?.isLetter == true ? following : nil
        let input = Array(lower)
        let neighbours = index.neighbours(of: lower, allowTwo: !attested && !titleKnown && status == .unknown)
        let candidates = Set(system + neighbours + [native].compactMap { $0 })

        // System rank and automatic correction can come from the same provider.
        // Keep a separate veto from corpus evidence, including plausible neighbours
        // that fail the stricter checks for actually writing a replacement.
        var strongestSingleEdit: Int?
        func rankCandidate(_ candidate: String) -> Candidate? {
            guard candidate != lower, !exclusions.contains(candidate),
                  let shape = UserDictionaryEntry(candidate, kind: .word), shape.language == source,
                  shape.normalized == candidate else { return nil }
            let edit = Self.oneEdit(lower, candidate)
            let letters = Array(candidate)
            if edit == nil {
                guard !attested, status == .unknown, !titleKnown,
                      input.count >= 6, letters.count >= 6,
                      input.prefix(2) == letters.prefix(2) || input.suffix(2) == letters.suffix(2),
                      SpellingIndex.within(input, letters, edits: 2) else { return nil }
            }
            let custom = lexicon.isCustomWord(candidate, in: source)
            let frequency = model?.frequency(candidate, in: source) ?? 0
            let written = model?.writtenCount(candidate) ?? 0
            let noun = model?.nounEvidence(candidate) == true
            let tail = model?.extendedCount(candidate) ?? 0
            let rank = system.firstIndex(of: candidate)
            let approved = native == candidate
            let left = preceding.map { model?.pairCount($0, candidate) ?? 0 } ?? 0
            let right = followingWord.map { model?.pairCount(candidate, $0) ?? 0 } ?? 0
            let context = [left, right].reduce(0) { $0 + ($1 >= 5 ? 13 : $1 >= 2 ? 7 : 0) }
            let mechanical = edit == .repeatedLetter || edit == .transposition
            let family = noun && (written > 0 || (tail == 0 && edit == .insertionDeletion))
            let evidence = max(min(50, frequency), family ? 51 : written >= 3 ? 44 : 34)
            let trusted = written >= 2 || family || frequency >= 42
            let strong = approved && rank == 0
            var eligible = true
            var bonus = edit?.rawValue ?? -12
            if edit == nil {
                // A second edit requires an intact anchor and independent confirmation.
                guard trusted || (tail >= 20 && strong) else { return nil }
                let phonetic = source == .russian && written >= 3 && frequency >= 40
                    && SpellingKeyboard.vowelConfusion(input, letters)
                if phonetic { bonus += 8 }
                eligible = phonetic || ((approved || context >= 7 || (written >= 3 && frequency >= 40 && input.count >= 8))
                    && (input.last == letters.last || input.count >= 8 || context >= 7))
            } else if edit == .substitution,
                      let pair = zip(input, letters).first(where: { $0 != $1 }),
                      SpellingKeyboard.nearby(pair.0, pair.1) {
                bonus += 4
            }
            // Repetition and transposition are both mechanical. Distinguish
            // forms with broad written support without favouring a particular
            // keyboard mapping or allowing one extremely common word to dominate.
            let localScore = evidence + (mechanical ? Typo.transposition.rawValue : edit?.rawValue ?? 0)
                + (written >= 10 ? 6 : written >= 2 ? 3 : 0)
            // A shortening already loses to an attested full-length alternative
            // in winner(). It must not also veto that alternative here.
            if edit != nil, letters.count >= input.count || mechanical,
               frequency >= 32 || written > 0 || family {
                strongestSingleEdit = max(strongestSingleEdit ?? localScore, localScore)
            }
            if !custom {
                guard trusted || frequency >= 32 || written > 0 || tail >= 10 ||
                        (strong && letters.count >= 7 && (mechanical || frequency >= 28)) else { return nil }
                if input.count == 3 && (edit != .transposition || frequency < 58) { return nil }
                if status == .known && (rank != 0 || frequency < 48 || edit == .substitution) { return nil }
                if !approved && !family && frequency < 32 && written < 2 { return nil }
                // App and personal names often resemble a noun missing its final letter.
                if original.first?.isUppercase == true && letters.count > input.count &&
                    candidate.hasPrefix(lower) && context == 0 && frequency < 42 { eligible = false }
                if input.count == 4 && context == 0 && (!mechanical || letters.count < 4) { eligible = false }
                if writtenSource > 0 && !(strong && input.count >= 7 && frequency >= 36) { eligible = false }
                if edit == .insertionDeletion && input.count > letters.count && context == 0
                    && (input.first != letters.first || input.last != letters.last) { eligible = false }
                if edit == .substitution && input.last != letters.last && context == 0
                    && frequency < 45 && written < 10 { eligible = false }
                if titleKnown && (rank != 0 || frequency < 44 || sourceFrequency > 24) { eligible = false }
                if attested {
                    // A subtitle occurrence can be a misspelling. Require agreement
                    // with the independent system correction before revisiting it.
                    let corroborated = approved && (rank == 0 || (rank == 1 && written > 10))
                    let established = (mechanical && frequency >= 40) ||
                        (edit == .repeatedLetter && input.count >= 8 && frequency >= 32) ||
                        (frequency >= 42 && (written >= 2 || input.count >= 8)) ||
                        (input.count >= 8 && frequency >= 36 && written > 0)
                    if !corroborated || !established { eligible = false }
                    if extended > 0 && context == 0 {
                        if input.first != letters.first || input.last != letters.last { eligible = false }
                        if input.count < 7 && edit != .transposition &&
                            !(edit == .insertionDeletion && input.count < letters.count) &&
                            !(source == .russian && frequency >= 43) { eligible = false }
                    }
                }
                if !trusted && !strong && context == 0 { eligible = false }
                if frequency < 36 && written < 2 && !noun && !strong { eligible = false }
                if !approved && rank != 0 && !mechanical && context == 0 && !family && edit != nil { eligible = false }
            }
            let rendered = original.first?.isUppercase == true
                ? candidate.prefix(1).uppercased() + candidate.dropFirst() : candidate
            let validated = custom || family
            if approved && edit == .insertionDeletion && input.count < letters.count { bonus += 2 }
            // Cap the advantage of common short words. Keep plausible alternatives
            // in the competition even when they cannot trigger a replacement.
            let score = (custom ? 74 : evidence) + bonus + context + (approved ? 8 : 0)
                + (rank.map { max(0, 7 - $0 * 2) } ?? 0) + (written >= 2 ? 3 : 0)
            return Candidate(word: rendered, score: score, eligible: eligible, edit: edit,
                             validated: validated, context: context, evidence: evidence, localScore: localScore)
        }
        let ranked = candidates.compactMap(rankCandidate)
        guard let best = Self.winner(ranked, original: original) else { return nil }
        // Veto only after ranking. Dropping a weak winner from the candidate
        // pool could silently promote a different, less reliable word.
        // An inflection can share a suffix with an unrelated word. Without
        // context or a matching suggestion, require an intact stem anchor.
        if best.edit == nil, best.context == 0 {
            let word = best.word.lowercased()
            guard word.prefix(2) == lower.prefix(2) || native == word || system.contains(word) else { return nil }
        }
        if let strongestSingleEdit, best.context == 0,
           !lexicon.isCustomWord(best.word.lowercased(), in: source) {
            guard best.edit != nil, best.localScore >= strongestSingleEdit else { return nil }
        }
        // An isolated Russian stem can fit several grammatical forms. If a
        // competing ending is more common, wait for a phrase that disambiguates it.
        if source == .russian, best.edit == .substitution, best.context == 0,
           input.count >= 6, !attested, !best.validated {
            let word = best.word.lowercased()
            let frequency = model?.frequency(word, in: source) ?? 0
            let stem = String(word.dropLast())
            // Query the corrected stem itself. A typo at the start of the input
            // could otherwise hide a competing suffix from the anchored index.
            if "абвгдеёжзийклмнопрстуфхцчшщъыьэюя".contains(where: {
                (model?.frequency(stem + String($0), in: source) ?? 0) > frequency
            }) { return nil }
        }
        guard best.validated || lexicon.status(of: best.word.lowercased(), in: source) == .known ||
              (best.word != best.word.lowercased() && lexicon.status(of: best.word, in: source) == .known)
              else { return nil }
        return ManualEdit(span: span, original: original, replacement: best.word, target: source)
    }

    private struct Candidate {
        let word: String
        let score: Int
        let eligible: Bool
        let edit: Typo?
        let validated: Bool
        let context: Int
        let evidence: Int
        let localScore: Int
        var distance: Int { edit == nil ? 2 : 1 }
    }

    private static func winner(_ candidates: [Candidate], original: String) -> Candidate? {
        let nearest = candidates.map(\.distance).min()
        let ranked = candidates.filter { $0.distance == nearest }.sorted { $0.score > $1.score }
        guard let best = ranked.first, best.eligible, best.score >= (best.distance == 2 ? 32 : 43),
              ranked.count == 1 || best.score - ranked[1].score >= (best.distance == 2 ? 12 : 7) else { return nil }
        if best.context == 0 {
            // If an alternative to removing a letter is also well attested,
            // prefer leaving the choice to the next word over shortening the input.
            if best.edit == .insertionDeletion && best.word.count < original.count &&
                ranked.dropFirst().contains(where: { $0.word.count >= original.count && $0.evidence >= 42 }) {
                return nil
            }
            if best.edit == .substitution && best.word.last != original.last &&
                ranked.dropFirst().contains(where: { $0.edit == .repeatedLetter && $0.evidence >= 42 }) {
                return nil
            }
        }
        return best
    }
}
