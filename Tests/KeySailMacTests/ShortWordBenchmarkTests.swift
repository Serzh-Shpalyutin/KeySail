import Foundation
import Testing
import KeySailCore
import KeySailMac

/// Frozen before tuning. No dictionary-based filtering, including ambiguous
/// targets. Every count refers to a planner decision on synthetic text.
@MainActor
struct ShortWordBenchmarkTests {
    private let samples: [(InputLanguage, String)] = [
        (.english, "to it of in is me we he my be do no on so at go if up oh as an or us by am uh ok hi"),
        (.english, "you the and for are don not was all but can get him out she got her how now one did his let see who why yes had has hey man our say too way any off day god sir"),
        (.russian, "не ты на он вы да мы но бы за же из ну от по то их до ее ли со эй ни об во ей им уж"),
        (.russian, "что это как мне нет так все его она они для был вас вот нас вам где еще или кто нам там уже мой чем ему раз моя тут без лет ним них сэр том эти мог мои ней под")
    ]
    private let controls: [(InputLanguage, String)] = [
        (.english, "vs pf bp dj ft pm am hr ms kg cm ml mm dr mr jr sr tel com org net io ru en EU JP AI IT OK NS TT LF YT B[ J, API api ID id IP ip UX ui JS ts SQL git mac iOS npm PHP URL www css ssh RAM CPU KB GB AI UK US TV Mr Dr OK Hi Tom Sam Ann Jim May Bob Dan Ray Max Leo Ed Al Li Ben Don Joe Eve Amy Ian Luke John Jane hello, no! a.b a,b go. user@host http://x.ru 2fa abc123 iPhone HiТест LF YT RFR lF xNj"),
        (.russian, "ру ща фе ин рук рун гр цу фт гы км см кг мг лв РФ ФР ФБР шт шт. Шт ног Ног Ша ша том Том мир Мир Лев Ева Ян Аня Ира Оля Юля Лев Лия Лена Игорь Иван Анна Сергей ИТ РФ США ООО ВУЗ ЗАО ОК ФИО см мм км кг руб мб гб кб мл мг им др ул гг гл пр тв ок да, нет! он. hiДа рШ РШ ИГЕ"),
        (.english, "hello Swift GitHub friend high hill highlight young income office assignment science theme that there today they people example computer business sentence question request answer almost away available"),
        (.russian, "привет друг хорошо сегодня английский работа спасибо встреча сейчас вообще конечно должен женщина большой сторона очень каждый смотреть если завтра иногда еще тогда который тоже русский")
    ]
    private let mixed: [(InputLanguage, String)] = [
        (.english, "привет my"), (.russian, "Hi my друг"), (.english, "я за API"),
        (.english, "мир is"), (.russian, "hello ты"), (.english, "привет Tom"),
        (.russian, "hello Лев"), (.english, "как go"), (.english, "да hi,"),
        (.russian, "hi да,"), (.english, "шт my"), (.english, "Ша you"),
        (.russian, "hello шт"), (.english, "ног and"), (.russian, "hi мир"),
        (.english, "РШ my"), (.english, "Ру friend"), (.russian, "vs друг"), (.russian, "tot друг"), (.english, "Ш Java"), (.russian, "мистер Иге"),
        (.russian, "git да"), (.english, "Рш. my"), (.english, "Рш  my")
    ]

    @Test
    func shortWordBenchmark() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let model = try FrequencyLanguageModel(contentsOf: root.appendingPathComponent("Data/LanguageModel/LanguageModel.json"))
        let planner = AutomaticEditPlanner(model: model)
        let lexicon = SystemLexicon()
        let converter = LayoutConverter()
        func plan(_ text: String, _ source: InputLanguage, early: Bool = false) -> ManualEdit? {
            if early {
                return planner.partialWord(text, start: 0, cursor: text.utf16.count, source: source, lexicon: lexicon)
            }
            return planner.completedWord(text + " ", start: 0, cursor: text.utf16.count + 1, source: source, lexicon: lexicon)
        }
        func matches(_ text: String, _ source: InputLanguage, _ expected: String, early: Bool = false,
                     retrospective: Bool = false) -> Bool {
            guard let edit = plan(text, source, early: early),
                  let range = Range(NSRange(location: edit.span.location, length: edit.span.length), in: text),
                  text[range] == edit.original, edit.target == (retrospective ? source : source.opposite)
            else { return false }
            return text.replacingCharacters(in: range, with: edit.replacement) == expected
        }
        var keep = mixed
        for (target, list) in samples {
            let words = list.split(separator: " ").map(String.init)
            let source = target.opposite
            let left = target == .english ? "hello " : "привет "
            let right = target == .english ? " friend" : " друг"
            var boundary = 0, early = 0, title = 0, comma = 0, previous = 0, following = 0
            for word in words {
                let wrong = try #require(converter.convert(word, from: target))
                let capital = try #require(converter.convert(word.capitalized, from: target))
                if matches(wrong, source, word) { boundary += 1 }
                if matches(wrong, source, word, early: true) { early += 1 }
                if matches(capital, source, word.capitalized) { title += 1 }
                if matches(wrong + ",", source, word + ",") { comma += 1 }
                if matches(left + wrong, source, left + word) { previous += 1 }
                if matches(wrong + right, target, word + right, retrospective: true) { following += 1 }
                let shifted = try #require(converter.convert(word.uppercased(), from: target))
                keep.append((source, shifted))
                for form in [word, word.capitalized, word.uppercased(), word + ","] {
                    keep.append((target, form))
                }
            }
            let pair = words[0].count == 2
            #expect(boundary >= (pair ? 17 : 37))
            #expect(early >= (pair ? 9 : 34))
            #expect(title >= (pair ? 17 : 37))
            #expect(comma >= (pair ? 17 : 37))
            #expect(previous >= (pair ? 17 : 37))
            #expect(following >= (pair ? 16 : 36))
            print("SHORT \(target) length=\(words[0].count) n=\(words.count) boundary=\(boundary) early=\(early) title=\(title) comma=\(comma) previous=\(previous) following=\(following)")
        }
        for (language, list) in controls {
            keep += list.split(separator: " ").map { (language, String($0)) }
        }
        var falseBoundary = 0, falseEarly = 0, prefixCount = 0, falsePrefix = 0
        for (language, text) in keep {
            if plan(text, language) != nil { falseBoundary += 1 }
            if plan(text, language, early: true) != nil { falseEarly += 1 }
            if text.allSatisfy(\.isLetter) {
                for length in [2, 3] where length < text.count {
                    prefixCount += 1
                    if plan(String(text.prefix(length)), language, early: true) != nil { falsePrefix += 1 }
                }
            }
        }
        #expect(falseBoundary == 0)
        #expect(falseEarly == 0)
        #expect(falsePrefix == 0)
        print("KEEP n=\(keep.count) boundary=\(falseBoundary) early=\(falseEarly) prefixes=\(falsePrefix)/\(prefixCount)")
    }
}

extension ShortWordBenchmarkTests {
    @Test
    func corpusControls() throws {
        struct Language: Decodable { let frequency: [String: Int] }
        struct Corpus: Decodable { let languages: [String: Language] }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Data/LanguageModel/LanguageModel.json"))
        let model = try FrequencyLanguageModel(contentsOf: root.appendingPathComponent("Data/LanguageModel/LanguageModel.json"))
        let corpus = try JSONDecoder().decode(Corpus.self, from: data)
        let planner = AutomaticEditPlanner(model: model)
        let lexicon = SystemLexicon()
        for source in InputLanguage.allCases {
            let code = source == .english ? "en" : "ru"
            let frequencies = try #require(corpus.languages[code]?.frequency)
            let prefixes = Set(frequencies.keys.flatMap { word in
                [2, 3].compactMap { word.count > $0 ? String(word.prefix($0)) : nil }
            })
            var hits = 0, count = 0, prefixHits = 0
            for prefix in prefixes {
                if planner.partialWord(prefix, start: 0, cursor: prefix.utf16.count, source: source, lexicon: lexicon) != nil {
                    prefixHits += 1
                }
            }
            for word in frequencies.keys where (2...3).contains(word.count) && lexicon.status(of: word, in: source) == .known {
                for form in [word, word.capitalized, word + ",", word + ".", word + ";"] {
                    count += 1
                    if planner.completedWord(form + " ", start: 0, cursor: form.utf16.count + 1,
                                              source: source, lexicon: lexicon) != nil {
                        hits += 1
                    }
                }
            }
            #expect(count > 3000)
            #expect(hits == 0)
            #expect(prefixHits == 0)
            print("EXTRA \(code) controls=\(hits)/\(count) prefixes=\(prefixHits)/\(prefixes.count)")
        }
    }
}
