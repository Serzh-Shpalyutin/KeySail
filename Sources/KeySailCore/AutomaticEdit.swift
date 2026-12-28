/// Precision-first correction based on spelling, word frequency, letter
/// patterns, and adjacent words. Pure decision; no keyboard monitoring here.
public struct AutomaticEditPlanner: Sendable {
    private let manual = ManualEditPlanner()
    private let engine = CorrectionEngine()
    private let model: FrequencyLanguageModel?

    public init(model: FrequencyLanguageModel? = nil) { self.model = model }

    public func completedWord(
        _ suffix: String, start: Int, cursor: Int,
        source: InputLanguage, lexicon: some Lexicon, exclusions: Set<String> = [],
        contextExclusions: Set<String> = [], undone: TextSpan? = nil
    ) -> ManualEdit? {
        guard suffix.last == " ", let beforeSpace = suffix.dropLast().last, !beforeSpace.isWhitespace,
              start >= 0, cursor >= start, suffix.utf16.count == cursor - start,
              suffix.utf16.count <= ManualEditPlanner.lookBehind else { return nil }
        let body = String(suffix.dropLast())
        let previous = previousWord(in: body, start: start)
        var lastEdit: ManualEdit?
        if let edit = manual.preceding(suffix, start: start, cursor: cursor), edit.target == source.opposite {
            lastEdit = decide(edit, previous: previous, source: source, lexicon: lexicon, exclusions: exclusions, early: false)
        }
        if lastEdit == nil, model != nil {
            lastEdit = punctuatedEdit(body, start: start, cursor: cursor - 1, previous: previous,
                                       source: source, lexicon: lexicon, exclusions: exclusions)
        }
        if let undone, let lastEdit, BoundaryTiming.overlapsUndo(lastEdit.span, undone: undone) { return nil }
        guard model != nil, body.contains(where: Self.wordSpace) else { return lastEdit }
        let excluded = contextExclusions.union(exclusions)
        if let pair = adjacentEdit(in: body, start: start, cursor: cursor - 1, source: source,
                                   lastEdit: lastEdit, lexicon: lexicon, exclusions: excluded) {
            if let undone, BoundaryTiming.overlapsUndo(pair.span, undone: undone) { return lastEdit }
            if start == 0, lastEdit != nil, pair.original.contains(where: Self.wordSpace),
               let triple = shortPhrase(body, pair: pair, source: source, lexicon: lexicon, exclusions: excluded),
               undone.map({ !BoundaryTiming.overlapsUndo(triple.span, undone: $0) }) ?? true {
                return triple
            }
            return pair
        }
        if let lastEdit { return lastEdit }
        guard let opening = missedOpening(in: body, start: start, cursor: cursor - 1, source: source,
                                          lexicon: lexicon, exclusions: excluded) else { return nil }
        if let undone, BoundaryTiming.overlapsUndo(opening.span, undone: undone) { return nil }
        return opening
    }

    private static func wordSpace(_ c: Character) -> Bool { c == " " || c == "\u{a0}" }

    /// Two missed boundaries in a short fresh field. Never walk backwards
    /// through a document. The last two tokens already passed adjacentEdit.
    private func shortPhrase(_ body: String, pair: ManualEdit, source: InputLanguage,
                             lexicon: some Lexicon, exclusions: Set<String>) -> ManualEdit? {
        guard let model, !exclusions.contains(body.lowercased()),
              let space = body.firstIndex(where: Self.wordSpace), body[body.index(after: space)...] == pair.original,
              pair.original.filter(Self.wordSpace).count == 1 else { return nil }
        let first = String(body[..<space])
        guard (4...20).contains(first.count), first.first?.isLetter == true, first.dropFirst().allSatisfy(\.isLowercase),
              pair.span.location == first.utf16.count + 1,
              let candidate = manual.preceding(first, start: 0, cursor: first.utf16.count),
              candidate.target == source.opposite, candidate.replacement.allSatisfy(\.isLetter),
              (model.frequency(candidate.replacement, in: candidate.target) ?? 0) >= 45,
              lexicon.status(of: first.lowercased(), in: source) == .unknown,
              lexicon.status(of: candidate.replacement.lowercased(), in: candidate.target) == .known,
              decide(candidate, previous: nil, source: source, lexicon: lexicon,
                     exclusions: exclusions, early: false) != nil else { return nil }
        let result = candidate.replacement + String(body[space]) + pair.replacement
        guard !exclusions.contains(result.lowercased()),
              pair.replacement.split(whereSeparator: Self.wordSpace).allSatisfy({ word in
                  word.count >= 3 && word.allSatisfy(\.isLowercase) &&
                      (model.frequency(String(word), in: pair.target) ?? 0) >= 35
              }) else { return nil }
        return ManualEdit(span: .init(location: 0, length: body.utf16.count), original: body,
                          replacement: result, target: pair.target)
    }

    /// Keep a whole-token reading first (the final period can be Ю).
    /// Peel only balanced prose delimiters and a bounded punctuation suffix.
    private func punctuatedEdit(_ body: String, start: Int, cursor: Int, previous: String?,
                                source: InputLanguage, lexicon: some Lexicon,
                                exclusions: Set<String>) -> ManualEdit? {
        guard let last = body.last, ".,!?;:…)»”“\"".contains(last),
              var token = body.split(whereSeparator: \.isWhitespace).last,
              start == 0 || token.startIndex != body.startIndex,
              !exclusions.contains(String(token).lowercased()) else { return nil }
        var location = cursor - token.utf16.count
        let pairs: [Character: Character] = ["(": ")", "«": "»", "“": "”", "„": "“", "\"": "\""]
        var unwrapped = false
        for _ in 0..<4 {
            if !unwrapped, let first = token.first, let closer = pairs[first], token.last == closer {
                token = token.dropFirst().dropLast()
                location += 1
                unwrapped = true
            } else if let end = token.last, ".,!?;:…".contains(end) {
                token = token.dropLast()
            } else { return nil }
            guard token.count >= 2 else { return nil }
            if let first = token.first, pairs[first] != nil && !unwrapped { continue }
            guard let edit = manual.selected(String(token), span: .init(location: location, length: token.utf16.count)),
                  edit.target == source.opposite else { continue }
            if let result = decide(edit, previous: previous, source: source, lexicon: lexicon,
                                   exclusions: exclusions, early: false) { return result }
        }
        return nil
    }

    /// Two missed boundaries followed by a deliberate change of language.
    /// Only reconsider a sentence-initial, early-eligible title before two
    /// frequent, correctly spelled words in opposite languages. No scan back.
    private func missedOpening(in body: String, start: Int, cursor: Int, source: InputLanguage,
                               lexicon: some Lexicon, exclusions: Set<String>) -> ManualEdit? {
        guard let model, let separator = body.lastIndex(of: " ") else { return nil }
        let prefix = body[..<separator]
        guard let middle = prefix.lastIndex(of: " ") else { return nil }
        let opening = prefix[..<middle]
        guard let token = opening.split(whereSeparator: \.isWhitespace).last,
              (2...3).contains(token.count), token.first?.isUppercase == true,
              token.dropFirst().allSatisfy(\.isLowercase), opening.hasSuffix(token),
              let converted = LayoutConverter().convert(String(token), from: source),
              (model.frequency(converted, in: source.opposite) ?? 0) >= 55 else { return nil }
        let before = opening[..<token.startIndex].last(where: { !$0.isWhitespace })
        guard before.map({ ".!?".contains($0) }) ?? (start == 0) else { return nil }
        let last = String(body[body.index(after: separator)...])
        let next = String(prefix[prefix.index(after: middle)...])
        guard last.count >= 2, last.allSatisfy(\.isLowercase), next.allSatisfy(\.isLowercase),
              (model.frequency(last, in: source) ?? 0) >= 50,
              (model.frequency(next, in: source.opposite) ?? 0) >= 50,
              model.supports(original: String(token), candidate: converted, source: source,
                             previous: nil, early: true),
              lexicon.status(of: last, in: source) == .known else { return nil }
        return adjacentEdit(in: String(prefix), start: start, cursor: cursor - last.utf16.count - 1,
                            source: source.opposite, lastEdit: nil, lexicon: lexicon, exclusions: exclusions)
    }

    /// A fast typist may have crossed the first Space before the AX snapshot.
    /// Re-evaluate only one complete neighbour, separated by one plain space.
    /// Never change the layout away from an already correct following word.
    private func adjacentEdit(in body: String, start: Int, cursor: Int,
                              source: InputLanguage, lastEdit: ManualEdit?,
                              lexicon: some Lexicon, exclusions: Set<String>) -> ManualEdit? {
        guard let model, let separator = body.lastIndex(where: Self.wordSpace) else { return nil }
        let left = body[..<separator]
        let comma = left.last == ","
        let stem = comma ? left.dropLast() : left
        guard stem.last?.isLetter == true,
              let token = stem.split(whereSeparator: \.isWhitespace).last,
              token.count <= 32,
              start == 0 || token.startIndex != body.startIndex else { return nil }
        let right = body[body.index(after: separator)...]
        let rightStart = cursor - right.utf16.count
        let target = lastEdit?.target ?? source
        let original = String(token)
        guard let converted = LayoutConverter().convert(original, from: target.opposite),
              converted.allSatisfy(\.isLetter),
              !exclusions.contains(original.lowercased()), !exclusions.contains(converted.lowercased()),
              !exclusions.contains(original.lowercased() + (comma ? "," : "")),
              !lexicon.isCustomWord(original, in: target.opposite)
        else { return nil }

        let following: String
        if let lastEdit {
            guard lastEdit.span.location == rightStart else { return nil }
            following = lastEdit.replacement
        } else {
            following = right.last.map({ ".,!?;:".contains($0) }) == true ? String(right.dropLast()) : String(right)
        }
        let word = following.lowercased()
        guard word.count >= 2, following.dropFirst().allSatisfy(\.isLowercase),
              LayoutConverter().convert(word, from: target) != nil,
              (model.frequency(word, in: target) ?? 0) >= 35,
              lexicon.status(of: word, in: target) == .known else { return nil }

        let joiner = (comma ? "," : "") + String(body[separator])
        let span = TextSpan(location: rightStart - joiner.utf16.count - original.utf16.count, length: original.utf16.count)
        let candidate = ManualEdit(span: span, original: original, replacement: converted, target: target)
        let pairCount = model.pairCount(converted, word)
        if original.count == 1 {
            guard !comma else { return nil }
            // A second independently verified wrong-layout word is
            // additional evidence, even for an unseen pair.
            let before = stem[..<token.startIndex].last(where: { !$0.isWhitespace })
            let sentenceInitial = before.map { ".!?".contains($0) } ?? (start == 0)
            let joint = lastEdit != nil && word.count >= 4 && sentenceInitial
                && !model.hasWordPrefix(String(right), in: source)
            if original == "Ш" {
                guard target == .english, ShortWordPolicy.followsEnglishI(word) || pairCount >= 2 else { return nil }
            } else {
                guard original.first?.isLowercase == true, converted != "i",
                      ShortWordPolicy.permitsSingleLetter(converted, target: target),
                      pairCount >= 2 || joint,
                      lexicon.status(of: converted, in: target) == .known else { return nil }
            }
        } else if target == .english, !comma, ShortWordPolicy.protected(original.lowercased()),
                  ShortWordPolicy.permitsAmbiguousInterjection(original: original, candidate: converted, following: word) {
            // Retrospective exception for a real interjection, never at its
            // own boundary. A verified English subject and attested phrase
            // outweigh the uncommon Russian reading; punctuation vetoes it.
            guard pairCount >= 5,
                  (model.frequency(converted, in: target) ?? 0) >= 55,
                  (model.frequency(original, in: target.opposite) ?? 100) <= 35,
                  lexicon.status(of: converted.lowercased(), in: target) == .known else { return nil }
        } else {
            let minimum = original.count <= 3 ? (pairCount >= 2 ? 40 : 50) : 35
            guard (model.frequency(converted, in: target) ?? 0) >= minimum
                    || lexicon.isCustomWord(converted, in: target),
                  decide(candidate, previous: nil, source: target.opposite, lexicon: lexicon,
                         exclusions: exclusions, early: false, following: word) != nil else { return nil }
        }
        guard let lastEdit else { return candidate }
        // Both words were typed on the wrong layout. Preserve one undo operation.
        return ManualEdit(span: .init(location: span.location, length: span.length + joiner.utf16.count + lastEdit.span.length),
                          original: original + joiner + lastEdit.original,
                          replacement: converted + joiner + lastEdit.replacement, target: target)
    }

    /// Only exact, high-confidence target words, not incomplete guesses.
    /// No early changes when the source resembles a known prefix.
    public func partialWord(
        _ suffix: String, start: Int, cursor: Int,
        source: InputLanguage, lexicon: some Lexicon, exclusions: Set<String> = [], undone: TextSpan? = nil
    ) -> ManualEdit? {
        guard model != nil, let last = suffix.last, !last.isWhitespace,
              let edit = manual.preceding(suffix, start: start, cursor: cursor),
              edit.original.count >= 2, edit.target == source.opposite else { return nil }
        let prefix = edit.original.lowercased()
        let target = edit.replacement.lowercased()
        let exact = decide(edit, previous: previousWord(in: suffix, start: start),
                           source: source, lexicon: lexicon, exclusions: exclusions, early: true)
        let livePrefix = model?.supportsLivePrefix(prefix, candidate: target, source: source) == true &&
            edit.original.allSatisfy(\.isLetter) && edit.original.dropFirst().allSatisfy(\.isLowercase) &&
            !ShortWordPolicy.protected(prefix) && !lexicon.isCustomWord(prefix, in: source) &&
            !lexicon.hasCustomPrefix(prefix, in: source) && !exclusions.contains(target) &&
            lexicon.status(of: prefix, in: source) == .unknown
        guard let result = exact ?? (livePrefix ? edit : nil) else { return nil }
        guard !exclusions.contains(where: { $0.hasPrefix(prefix) }) else { return nil }
        if let undone, BoundaryTiming.overlapsUndo(result.span, undone: undone) { return nil }
        if edit.original.count <= 3, let model {
            for longer in model.shortContinuations(prefix) {
                guard lexicon.status(of: longer, in: source) == .unknown else { return nil }
            }
        }
        // A missed Space can be recovered in the same edit when the
        // second word independently passed all early checks.
        if suffix.contains(" "),
           let pair = adjacentEdit(in: suffix, start: start, cursor: cursor, source: source,
                                   lastEdit: result, lexicon: lexicon, exclusions: exclusions) {
            if let undone, BoundaryTiming.overlapsUndo(pair.span, undone: undone) { return result }
            return pair
        }
        return result
    }

    private func previousWord(in suffix: String, start: Int) -> String? {
        let words = suffix.split(whereSeparator: \.isWhitespace)
        guard words.count >= 2,
              start == 0 || words.count >= 3 || suffix.first?.isWhitespace == true else { return nil }
        let word = words[words.count - 2]
        return (word.last == "," ? String(word.dropLast()) : String(word)).lowercased()
    }

    private func decide(_ edit: ManualEdit, previous: String?, source: InputLanguage,
                        lexicon: some Lexicon, exclusions: Set<String>, early: Bool, following: String? = nil) -> ManualEdit? {
        let original = edit.original.lowercased(), replacement = edit.replacement.lowercased()
        guard !exclusions.contains(original), !exclusions.contains(replacement),
              !lexicon.isCustomWord(original, in: source),
              !early || !lexicon.hasCustomPrefix(original, in: source) else { return nil }

        if edit.original.count == 1 {
            guard !early, (edit.original == original || edit.replacement == "I"),
                  ShortWordPolicy.permitsSingleLetter(replacement, target: edit.target),
                  let previous, previous.count >= 2,
                  LayoutConverter().convert(previous, from: edit.target) != nil,
                  lexicon.status(of: previous, in: edit.target) == .known else { return nil }
            return edit
        }

        // Case is checked on the actual candidate, including shifted symbols
        // that are uppercase letters in the other layout.
        guard edit.original.count <= 64,
              edit.replacement.allSatisfy(\.isLetter),
              !edit.replacement.allSatisfy(\.isUppercase),
              edit.replacement.dropFirst().allSatisfy(\.isLowercase),
              !ShortWordPolicy.protected(original) else { return nil }

        let titleCase = edit.replacement.first?.isUppercase == true
        if let model, original.count >= 4, model.frequency(original, in: source) != nil { return nil }
        let supported = model?.supports(original: original, candidate: replacement,
                                        source: source, previous: previous, early: early, following: following) ?? false
        if early, let model, !supported,
           !(titleCase && model.supportsCapitalizedWord(original: original, candidate: replacement, source: source, early: true)) {
            return nil
        }
        let targetStatus = lexicon.status(of: replacement, in: edit.target)
        guard targetStatus != .unavailable else { return nil }
        let attestedNoun = targetStatus == .unknown && source == .english && supported
            && model?.supportsNoun(original: original, candidate: replacement) == true
        // Restore casually typed names and weekdays without changing case.
        // Require independent corpus evidence and the exact capitalized entry.
        if targetStatus == .unknown, !attestedNoun, !titleCase, supported, let model,
           original.count >= 4, original.allSatisfy(\.isLetter),
           (model.frequency(replacement, in: edit.target) ?? 0) >= 35,
           !model.hasWordPrefix(original, in: source), !model.extendedPrefix(original),
           lexicon.status(of: original, in: source) == .unknown,
           lexicon.status(of: edit.replacement.prefix(1).uppercased() + replacement.dropFirst(),
                          in: edit.target) == .known {
            return edit
        }
        let sentenceInitial = previous == nil || previous?.last.map { ".!?".contains($0) } == true
        let precedingTarget = previous.flatMap { model?.frequency($0, in: edit.target) } ?? 0
        // The system checker accepts many arbitrary capitalized pairs as
        // initials. Require an independently confirmed common target and
        // still check the lowercase source below.
        let commonPair = original.count == 2 && (model?.frequency(replacement, in: edit.target) ?? 0) >= 55
            && ShortWordPolicy.permits(original: original, replacement: replacement, target: edit.target)
        let allowsTitleShort = titleCase && (original.count == 3 || commonPair)
            && (sentenceInitial || precedingTarget >= 40)
        if titleCase && edit.original.allSatisfy(\.isLetter) {
            // NSSpellChecker recognizes proper names in their original case.
            let exactSource = lexicon.status(of: edit.original, in: source)
            guard exactSource != .unavailable,
                  exactSource != .known || allowsTitleShort && targetStatus == .known else { return nil }
            if targetStatus == .unknown && !attestedNoun {
                guard let model, original.allSatisfy(\.isLetter),
                      lexicon.status(of: original, in: source) == .unknown,
                      lexicon.status(of: edit.replacement, in: edit.target) == .known,
                      model.supportsCapitalizedWord(original: original, candidate: replacement,
                                                    source: source, early: early) else { return nil }
                return edit
            }
        }
        guard targetStatus == .known || attestedNoun else { return nil }

        if original.contains(where: { !$0.isLetter }) {
            guard let model, supported else { return nil }
            return punctuationKeys(edit, original: original, replacement: replacement, source: source,
                                   lexicon: lexicon, model: model, exclusions: exclusions, early: early)
        }

        let sourceStatus = lexicon.status(of: original, in: source)
        guard sourceStatus != .unavailable else { return nil }
        // System dictionaries also accept obscure inflections and acronyms.
        // Both exceptions below require absence from the source corpus.
        if sourceStatus == .known {
            // Only a frequently observed directed pair can resolve a dictionary
            // collision on an otherwise absent two-letter source.
            if !early, original.count == 2, edit.original == original, commonPair,
               let model, model.frequency(original, in: source) == nil,
               let neighbour = following ?? previous,
               (following == nil ? model.pairCount(neighbour, replacement) : model.pairCount(replacement, neighbour)) >= 15,
               lexicon.status(of: neighbour, in: edit.target) == .known, supported { return edit }
            guard (edit.original == original || allowsTitleShort), original.count == 3, let model,
                  model.frequency(original, in: source) == nil,
                  !model.hasWordPrefix(original, in: source),
                  (model.frequency(replacement, in: edit.target) ?? 0) >= 65,
                  model.letterScore(replacement, in: edit.target) - model.letterScore(original, in: source) >= 6,
                  supported else { return nil }
            return edit
        }

        // An explicitly added dictionary word provides independent exact
        // target evidence, but it never overrides a valid source. New rare
        // words are applied at a completed boundary, not a typing prefix.
        if !early, original.count >= 3, sourceStatus == .unknown,
           lexicon.isCustomWord(replacement, in: edit.target),
           model?.frequency(original, in: source) == nil,
           model?.extendedCount(original) ?? 0 == 0 { return edit }

        if let model {
            if supported { return edit }
            // Source absent from corpus and rare but valid target words longer
            // than three letters can use the previous conservative dictionary
            // path only if they are missing from the compact model.
            guard !early, edit.original.count >= 4,
                  model.frequency(original, in: source) == nil,
                  model.frequency(replacement, in: edit.target) == nil else { return nil }
        } else if early { return nil }

        guard case let .replace(decision) = engine.evaluate(edit.original, source: source,
                                                          lexicon: lexicon, exclusions: exclusions),
              decision.replacement == edit.replacement else { return nil }
        return edit
    }

    private func punctuationKeys(_ edit: ManualEdit, original: String, replacement: String,
                                 source: InputLanguage, lexicon: some Lexicon, model: FrequencyLanguageModel,
                                 exclusions: Set<String>, early: Bool) -> ManualEdit? {
        // An English punctuation key may actually be a Russian letter.
        // Avoid punctuation-only strings, URLs and ordinary English
        // words with punctuation. Only a frequent complete candidate and
        // an implausible source may pass this stricter path.
        guard source == .english, edit.target == .russian,
              edit.original.count >= 2 else { return nil }
        let targetFrequency = model.frequency(replacement, in: .russian)
        let patternGap = model.letterScore(replacement, in: .russian) - model.letterScore(original, in: .english)
        if edit.original.count == 2 {
            guard !early, let targetFrequency, targetFrequency >= 55, patternGap >= 25,
                  !(edit.original.first?.isUppercase == true && edit.original.last?.isLetter == false),
                  ShortWordPolicy.permits(original: original, replacement: replacement, target: .russian) else { return nil }
        } else {
            if let targetFrequency {
                guard targetFrequency >= (early ? 30 : 28),
                      patternGap >= (early ? 18 : 12) else { return nil }
            } else {
                guard model.extendedCount(replacement) >= 10, patternGap >= 20 else { return nil }
            }
            if original.count <= 4, let mark = original.last, ".,;".contains(mark) {
                let stem = String(original.dropLast())
                let convertedStem = String(replacement.dropLast())
                // Don't consume an abbreviation's period, or a comma
                // after a much more frequent word (что, versus чтоб).
                guard !ShortWordPolicy.protected(stem),
                      !exclusions.contains(stem), !exclusions.contains(convertedStem),
                      (model.frequency(convertedStem, in: .russian) ?? 0) < (targetFrequency ?? 0) + 10,
                      !stem.allSatisfy(\.isLetter) || lexicon.status(of: stem, in: .english) == .unknown
                else { return nil }
            }
        }
        let fragments = original.split(whereSeparator: { !$0.isLetter }).map(String.init)
        guard fragments.reduce(0, { $0 + $1.count }) >= (edit.original.count == 2 ? 1 : 2) else { return nil }
        // Inside a long word an accidental short English suffix is
        // common. Require an implausible first fragment and strong
        // full-word evidence before discounting that suffix.
        let strongStart = fragments.first.map {
            $0.count >= 3 && !model.hasWordPrefix($0, in: .english) && !model.extendedPrefix($0)
        } == true && original.first?.isLetter == true && patternGap >= 18
        for (index, fragment) in fragments.enumerated() where fragment.count >= 2 {
            let frequency = model.frequency(fragment, in: .english) ?? 0
            let status = lexicon.status(of: fragment, in: .english)
            guard status != .unavailable else { return nil }
            if original.contains(".") {
                guard !ShortWordPolicy.protected(fragment) else { return nil }
                if strongStart && index == 1 && fragments.count == 2 && fragment.count == 3,
                   (targetFrequency ?? 0) >= 45, patternGap >= 25, frequency < 40,
                   !["com", "org", "net", "dev", "app", "edu", "gov", "xyz"].contains(fragment) { continue }
            }
            if strongStart && index > 0 && fragment.count <= 3 && !original.contains(".") { continue }
            guard frequency < 48, fragment.count < 3 || status != .known else { return nil }
        }
        return edit
    }
}
