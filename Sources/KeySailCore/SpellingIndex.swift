/// Two-letter anchors keep candidate search local. One edit cannot touch both
/// anchors on a word of five or more letters. For two edits we deliberately
/// require an intact anchor. System one-edit suggestions can also cover shorter words.
struct SpellingIndex: Sendable {
    private struct Key: Hashable {
        let length: Int
        let first: Character
        let second: Character
        let suffix: Bool

        init(_ letters: [Character], length: Int, suffix: Bool) {
            self.length = length
            first = suffix ? letters[letters.count - 2] : letters[0]
            second = suffix ? letters[letters.count - 1] : letters[1]
            self.suffix = suffix
        }
    }

    private struct Entry: Sendable {
        let word: String
        let letters: [Character]
    }

    private var buckets = [Key: [Entry]]()

    init(words: Set<String>) {
        for word in words where (3...32).contains(word.count) {
            let item = Entry(word: word, letters: Array(word))
            for end in [true, false] {
                buckets[Key(item.letters, length: item.letters.count, suffix: end), default: []].append(item)
            }
        }
    }

    func neighbours(of word: String, allowTwo: Bool = true) -> [String] {
        let input = Array(word)
        guard (3...32).contains(input.count) else { return [] }
        let limit = allowTwo && input.count >= 6 ? 2 : 1
        var results = Set<String>()
        for length in (input.count - limit)...(input.count + limit) {
            for end in [true, false] {
                let key = Key(input, length: length, suffix: end)
                for entry in buckets[key] ?? [] where entry.word != word {
                    if Self.within(input, entry.letters, edits: limit) { results.insert(entry.word) }
                }
            }
        }
        return results.sorted()
    }

    /// Stop at the first mismatch. At most two branching steps, no edit matrix.
    static func within(_ a: [Character], _ b: [Character], edits: Int) -> Bool {
        func matches(_ x: Int, _ y: Int, _ budget: Int) -> Bool {
            guard abs((a.count - x) - (b.count - y)) <= budget else { return false }
            var i = x, j = y
            while i < a.count && j < b.count && a[i] == b[j] { i += 1; j += 1 }
            if i == a.count || j == b.count { return true }
            guard budget > 0 else { return false }
            if i + 1 < a.count && j + 1 < b.count && a[i] == b[j + 1] && a[i + 1] == b[j],
               matches(i + 2, j + 2, budget - 1) { return true }
            return matches(i + 1, j + 1, budget - 1) || matches(i + 1, j, budget - 1)
                || matches(i, j + 1, budget - 1)
        }
        return matches(0, 0, edits)
    }
}

enum SpellingKeyboard {
    private static let positions: [Character: (x: Int, row: Int)] = {
        var result: [Character: (Int, Int)] = [:]
        for rows in [["qwertyuiop", "asdfghjkl", "zxcvbnm"],
                     ["йцукенгшщзхъ", "фывапролджэ", "ячсмитьбю"]] {
            for (row, keys) in rows.enumerated() {
                for (column, letter) in keys.enumerated() {
                    result[letter] = (2 * column + row, row)
                }
            }
        }
        return result
    }()

    /// Repeated unstressed vowel confusions in otherwise identical Russian stems.
    static func vowelConfusion(_ input: [Character], _ candidate: [Character]) -> Bool {
        guard input.count == candidate.count else { return false }
        let changes = zip(input, candidate).filter { $0 != $1 }
        return changes.count == 2 && changes.allSatisfy { a, b in
            (a == "а" && b == "о") || (a == "о" && b == "а")
                || (a == "и" && b == "е") || (a == "е" && b == "и")
        }
    }

    static func nearby(_ from: Character, _ to: Character) -> Bool {
        guard from != to, let a = positions[from], let b = positions[to] else { return false }
        let dx = abs(a.x - b.x)
        return a.row == b.row ? dx == 2 : abs(a.row - b.row) == 1 && dx == 1
    }
}
