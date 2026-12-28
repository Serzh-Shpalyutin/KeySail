/// Curated common 2–3 letter words: short random strings and abbreviations
/// must not trigger a layout change solely because a dictionary accepts them.
enum ShortWordPolicy {
    private static let russian: Set<String> = Set("""
    да не на но ни мы вы он ты то те та от до за из по об со во ко же ли бы уж их им ей ее её ну эй ах ох ой ух
    как что где кто чем тут там так это вот нет чем для при над под без про раз два три все всё сам мои мой нас вас мне мне нам вам его ее она они чем был год дом мир сын сон чай суп сад кот лес рот рис пол зал лев лук нос ухо дух дар дам дан дал дай ем еда лед лёд ход шёл шел еле
    """.split(whereSeparator: \.isWhitespace).map(String.init))
    private static let english: Set<String> = Set("""
    am an as at be by do go he hi if in is it me my no of oh ok on or ox so to up us we
    act add age all and any are arm art ask bad bag bar bat bed big box boy bus but buy can cap car cat cop cup cut dad day did die dog dry due ear eat end era eye fan far fat few fit fix fly for fun gas get god got guy had has hat her hey him hip his hit hot how ice ill ink jam job joy key kid lab law lay led let lie lip lit lot low mad man map may met mix mom net new nor not now nut oak odd off oil old one our out owe own pad pan pay pen pet pie pin pit pop pot put ran raw red rid rip row run sad sat say sea see set sew she shy sin sip sir sit six ski sky sly son sow sub sun tab tag tan tap tea ten the tie tin tip toe ton too top toy try two use van vet via war was way web wet who why win won wow yak yes yet you zoo
    """.split(whereSeparator: \.isWhitespace).map(String.init))
    // Common identifiers and language codes deliberately stay as typed.
    private static let unchanged: Set<String> = Set("""
    id ip ui ux js ts css api sql git npm ssh url www ru en os ios mac ram cpu gpu dns sdk cli kb mb gb tb
    vs dj jr bp pf
    кб мб гб шт руб фио ша ща фе гы ру фт гр
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    static func protected(_ original: String) -> Bool { unchanged.contains(original) }

    /// A valid interjection remains protected at its own boundary. Permit a
    /// later reconsideration only for a complete English conditional subject.
    static func permitsAmbiguousInterjection(original: String, candidate: String, following: String) -> Bool {
        let interjection = "\u{0448}\u{0430}"
        return original == interjection
            && candidate.lowercased() == "if"
            && ["you", "he", "she", "we", "they", "it"].contains(following)
    }

    static func permits(original: String, replacement: String, target: InputLanguage) -> Bool {
        guard !unchanged.contains(original) else { return false }
        return (target == .russian ? russian : english).contains(replacement)
    }

    /// A one-character token needs additional preceding-word context, handled
    /// by AutomaticEditPlanner rather than the isolated-word engine.
    static func permitsSingleLetter(_ targetWord: String, target: InputLanguage) -> Bool {
        (target == .russian ? ["я", "и", "в", "а", "к", "с", "у", "о"] : ["a", "i"]).contains(targetWord)
    }
    /// Pronoun I is only inferred retrospectively in clear grammatical context.
    private static let englishFirstPersonFollowers: Set<String> = [
        "am", "was", "have", "had", "will", "would", "can", "could", "should", "must",
        "do", "did", "think", "know", "want", "love", "like", "need", "hope", "feel",
        "see", "mean", "believe", "understand", "agree", "remember", "work", "live", "go"
    ]
    static func followsEnglishI(_ word: String) -> Bool { englishFirstPersonFollowers.contains(word) }

}
