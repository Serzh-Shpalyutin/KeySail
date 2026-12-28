import Foundation

/// A local, conservative sentence-case pass on a completed RU/EN word.
/// The context is a bounded suffix, not a document or keyboard history.
public struct CapitalizationPlanner: Sendable {
    public init() {}

    // A proper name or product can also be a dictionary word ("May",
    // "Любовь"). Only unambiguous common connective words and a small set
    // of ordinary prose words are eligible for automatic lowercasing.
    private static let ordinaryLower = Set("""
    and or but so if because although however therefore then also yet while when where whether
    the a an this that these those it is are was were be been being have has had do does did
    not no yes very just really still already again sometimes always never here there now
    beginning start end next previous first second last hello thanks please good better
    я и а но или либо да нет не ни же ли бы что чтобы если когда где куда откуда как почему
    потому поэтому однако зато также тоже ведь уже ещё еще только даже именно просто
    это этот эта эти тот та те тут там здесь тогда сейчас потом снова всегда никогда
    очень почти совсем вполне действительно конечно возможно наверное хорошо лучше
    начало конец сначала дальше следующий следующая сначала затем после перед привет спасибо пожалуйста
    """.split(whereSeparator: \.isWhitespace).map(String.init))
    private static let abbreviations: Set<String> = [
        "г", "ул", "д", "стр", "рис", "им", "руб", "коп", "т", "т.д", "т.п", "т.е", "др", "пр", "см",
        "mr", "mrs", "ms", "dr", "prof", "sr", "jr", "st", "vs", "etc", "fig", "no", "inc", "ltd", "e.g", "i.e"
    ]

    /// One missed Space was observed in this same short, plain editor.
    /// Only reconsider the preceding word, never scan a draft for errors.
    public func missedBoundary(_ suffix: String, boundary: ClosedRange<Int>,
                               lexicon: some Lexicon, exclusions: Set<String> = [],
                               undone: TextSpan? = nil) -> ManualEdit? {
        guard suffix.utf16.count <= ManualEditPlanner.lookBehind,
              suffix.last == " " || suffix.last == "\u{a0}" else { return nil }
        let body = suffix.dropLast()
        guard let separator = body.lastIndex(where: { $0.isWhitespace }),
              body[separator] == " " || body[separator] == "\u{a0}" else { return nil }
        let next = body[body.index(after: separator)...]
        guard (1...32).contains(next.count), next.allSatisfy(\.isLetter) else { return nil }
        let prefix = String(body[...separator])
        let cursor = prefix.utf16.count
        guard boundary.contains(cursor),
              let edit = completedWord(prefix, start: 0, cursor: cursor, lexicon: lexicon,
                                       exclusions: exclusions, undone: undone),
              edit.original.first?.isLowercase == true, edit.replacement.first?.isUppercase == true
        else { return nil }
        return edit
    }

    /// Search requests are not prose. Capitalize only the first token of
    /// a confirmed Spotlight query. An already-approved layout edit may
    /// be a partial word, so fold the initial capital into that same edit.
    public func queryStart(_ edit: ManualEdit, lexicon: some Lexicon, exclusions: Set<String> = []) -> ManualEdit {
        let word = edit.replacement
        let lower = word.lowercased()
        guard edit.span.location == 0, let first = word.first, first.isLowercase,
              word.allSatisfy(\.isLetter), word.dropFirst().allSatisfy(\.isLowercase),
              !ShortWordPolicy.protected(lower), !exclusions.contains(lower),
              !lexicon.isCustomWord(lower, in: edit.target) else { return edit }
        let replacement = first.uppercased() + String(word.dropFirst())
        guard replacement.utf16.count == word.utf16.count else { return edit }
        return ManualEdit(span: edit.span, original: edit.original, replacement: replacement, target: edit.target)
    }

    public func completedWord(_ suffix: String, start: Int, cursor: Int,
                              lexicon: some Lexicon, exclusions: Set<String> = [],
                              undone: TextSpan? = nil, priorEdit: ManualEdit? = nil, capitalizeAtStart: Bool = true) -> ManualEdit? {
        guard start >= 0, cursor >= start, cursor - start == suffix.utf16.count,
              suffix.utf16.count <= ManualEditPlanner.lookBehind,
              suffix.last == " " || suffix.last == "\u{a0}", let last = suffix.dropLast().last, !last.isWhitespace else { return priorEdit }

        // If layout/spelling already found a correction, apply sentence
        // casing to its virtual result, then return one atomic replacement.
        // Never sacrifice an earlier-word repair or create a second undo.
        if let priorEdit {
            let offset = priorEdit.span.location - start
            guard offset >= 0, offset + priorEdit.span.length <= suffix.utf16.count,
                  !priorEdit.replacement.contains(where: \.isWhitespace) else { return priorEdit }
            let ns = suffix as NSString
            let range = NSRange(location: offset, length: priorEdit.span.length)
            guard ns.substring(with: range) == priorEdit.original else { return priorEdit }
            let virtual = ns.replacingCharacters(in: range, with: priorEdit.replacement)
            let newCursor = start + virtual.utf16.count
            guard let casing = completedWord(virtual, start: start, cursor: newCursor,
                           lexicon: lexicon, exclusions: exclusions, undone: nil, capitalizeAtStart: capitalizeAtStart),
                  casing.span.location == priorEdit.span.location,
                  casing.original == priorEdit.replacement else { return priorEdit }
            return ManualEdit(span: priorEdit.span, original: priorEdit.original,
                              replacement: casing.replacement, target: priorEdit.target)
        }

        guard let raw = suffix.dropLast().split(whereSeparator: \.isWhitespace).last else { return nil }
        let rawOffset = cursor - 1 - raw.utf16.count
        guard rawOffset > start || start == 0 else { return nil }
        var body = raw
        var position = rawOffset
        while let c = body.first, "«“\"(".contains(c) {
            position += String(c).utf16.count
            body = body.dropFirst()
        }
        let openedQuote = position != rawOffset
        while let c = body.last, ".,!?;:…»”\")".contains(c) { body = body.dropLast() }
        let original = String(body)
        let lower = original.lowercased()
        guard (1...32).contains(original.count),
              let language = UserDictionaryEntry(original, kind: .word)?.language,
              let first = original.first, original.dropFirst().allSatisfy(\.isLowercase),
              !exclusions.contains(lower), !exclusions.contains(String(raw).lowercased()),
              !lexicon.isCustomWord(lower, in: language),
              !ShortWordPolicy.protected(lower),
              lexicon.status(of: lower, in: language) == .known else { return nil }
        let span = TextSpan(location: position, length: original.utf16.count)
        if let undone, BoundaryTiming.overlapsUndo(span, undone: undone) { return nil }

        let prefix = (suffix as NSString).substring(to: rawOffset - start)
        let preceding = prefix.reversed().drop(while: \.isWhitespace).reversed()
        let context = String(preceding)
        var upper = false
        var lowerCase = false
        if context.isEmpty {
            upper = start == 0 && capitalizeAtStart
        } else if let last = context.last {
            // Skip the inside of quoted speech after a colon, headings,
            // links, decimal numbers, initials, abbreviations and ellipses.
            if last == "." {
                let previous = String(context.dropLast().split(whereSeparator: \.isWhitespace).last ?? "")
                let normalized = previous.lowercased()
                upper = previous.count > 1 && previous.last?.isLetter == true
                    && !previous.contains(".") && !previous.contains("/") && !previous.contains("@")
                    && !Self.abbreviations.contains(normalized)
            } else if last == "!" || last == "?" {
                upper = true
            } else if last == "," || last == ";" || last == ":" {
                lowerCase = !openedQuote && Self.ordinaryLower.contains(lower)
            }
        }
        let replacement: String
        if upper && first.isLowercase {
            replacement = first.uppercased() + original.dropFirst()
        } else if lowerCase && first.isUppercase && (original.count > 1 || language == .russian || lower == "a") {
            replacement = lower
        } else { return nil }
        guard replacement != original else { return nil }
        return ManualEdit(span: span, original: original, replacement: replacement, target: language)
    }
}
