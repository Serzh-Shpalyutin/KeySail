import Foundation
import Testing
@testable import KeySailCore
import KeySailMac

/// Fixed synthetic fixtures only. Tests exercise layout priority, then spelling.
@MainActor
struct SpellingBenchmarkTests {
    @Test
    func coverage() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let model = try FrequencyLanguageModel(contentsOf: root.appendingPathComponent("Data/LanguageModel/LanguageModel.json"))
        let planner = SpellingPlanner(model: model)
        let layout = AutomaticEditPlanner(model: model)
        let lexicon = UserLexicon(base: SystemLexicon(), vocabulary: UserVocabulary())
        let examples: [(InputLanguage, String)] = [
            (.russian, "лубовь:любовь замечатльно:замечательно замечтательно:замечательно расказ:рассказ обьект:объект будующий:будущий чуство:чувство интерестно:интересно симпотичный:симпатичный празник:праздник здраствуйте:здравствуйте сейчасс:сейчас кагда:когда наврено:наверно кросивый:красивый увидил:увидел обсолютно:абсолютно попробывать:попробовать извените:извините паставить:поставить севодня:сегодня пожалуста:пожалуйста праграма:программа орфаграфия:орфография расскладка:раскладка клавиатруа:клавиатура автозамна:автозамена аппликацияя:аппликация привте:привет спасиба:спасибо здраствуй:здравствуй щастье:счастье ощибка:ошибка помошь:помощь довать:давать сабака:собака карова:корова малако:молоко камуникация:коммуникация роботает:работает вапрос:вопрос программистт:программист"),
            (.english, "langauge:language tomorow:tomorrow adress:address succesful:successful beleive:believe teh:the happend:happened exampel:example receve:receive reallly:really mesage:message writting:writing differnt:different comming:coming necesary:necessary wich:which accomodate:accommodate enviroment:environment communcation:communication corect:correct automtic:automatic spellingg:spelling keybord:keyboard speeling:spelling reserch:research thier:their frend:friend responsability:responsibility neccessary:necessary acknowlege:acknowledge")
        ]
        func correction(_ input: String, _ language: InputLanguage) -> String? {
            let text = input + " "
            let layoutEdit = layout.completedWord(text, start: 0, cursor: text.utf16.count, source: language, lexicon: lexicon)
            return (layoutEdit ?? planner.completedWord(text, start: 0, cursor: text.utf16.count,
                                                         source: language, lexicon: lexicon))?.replacement
        }
        let verbose = ProcessInfo.processInfo.environment["KEYSAIL_TEST_DETAILS"] == "1"
        for (language, list) in examples {
            for caps in [false, true] {
                var hits = 0, wrong = 0, falseFix = 0
                let pairs = list.split(separator: " ")
                for item in pairs {
                    let words = item.split(separator: ":").map(String.init)
                    let input = caps ? words[0].capitalized : words[0]
                    let expected = caps ? words[1].capitalized : words[1]
                    let result = correction(input, language)
                    if result == expected { hits += 1 }
                    else {
                        if result != nil { wrong += 1 }
                        if verbose { print("MISS", input, expected, result ?? "-") }
                    }
                    if let changed = correction(expected, language) {
                        falseFix += 1
                        if verbose { print("CONTROL", expected, changed) }
                    }
                }
                print("AUDIT", language, caps, pairs.count, hits, wrong, falseFix)
                #expect(falseFix == 0)
                #expect(wrong == 0)
                #expect(hits >= (language == .russian ? 35 : 26))
            }
        }
        let lists: [(InputLanguage, String)] = [
            (.russian, "работа неделя вопрос время телефон сообщение встреча сегодня завтра иногда человек всегда вместе начало документы пожалуйста спасибо напишите отправить сделать только можно хороший погода быстро открыть когда больше нужно русский сейчас клавиатура орфография раскладка приложение исправление программирование библиотека путешествие дружба объяснение утро"),
            (.english, "answer week question time phone message meeting today tomorrow sometimes people always together start documents please thanks write sending make only possible great weather quickly open when more should english right keyboard spelling layout application correction programming library travel friend explanation morning")
        ]
        let reserve: [(InputLanguage, String)] = [
            (.russian, "словарь рассвет собеседник дорога проверка ветер времяпрепровождение работающий сделайте цветок история внимание поддержка интересный счастливо проблема музыка получить утренний учитель правильно окошко прибор магазин воздух книга комната сегодня письмо друг машина пройти знакомый звезда дерево озеро учёба понимать несколько приветствие важный настроение"),
            (.english, "coffee travel university morning driver picture product information difficult opinion human summer breakfast enough certainly reason business science correct written maintain enjoy daughter degree birthday garden understand winter welcome football paper often space agree operation screen single tomorrow message weekend curious advertisement")
        ]
        for (group, fixtures) in [("TYPES", lists), ("RESERVE", reserve)] {
            for (language, list) in fixtures {
                var stats = Array(repeating: [0,0,0], count: 5)
                var controls = 0
                let alphabet = Array(language == .russian ? "абвгдеёжзийклмнопрстуфхцчшщъыьэюя" : "abcdefghijklmnopqrstuvwxyz")
                for (index, word) in list.split(separator: " ").enumerated() {
                    if let result = correction(String(word), language) {
                        controls += 1
                        if verbose { print("CONTROL", word, result) }
                    }
                    let w = Array(word)
                    let i = 1 + index % (w.count-2)
                    let j = (0..<(w.count-1)).map{ (i + $0) % (w.count - 1) }.first{w[$0] != w[$0+1]}!
                    func changed(_ c: Character) -> Character { alphabet[(alphabet.firstIndex(of:c)! + 3) % alphabet.count] }
                    var swap = w, omit = w, twice = w, other = w, two = w
                    swap.swapAt(j,j+1)
                    omit.remove(at:i)
                    twice.insert(w[i],at:i)
                    other[i] = changed(w[i])
                    two[i] = changed(w[i])
                    two[w.count-1] = changed(w.last!)
                    for (id, variant) in [swap, omit, twice, other, two].enumerated() {
                        let input = String(variant)
                        let result = correction(input, language)
                        stats[id][0] += 1
                        if result == String(word) { stats[id][1] += 1 }
                        else if let result {
                            stats[id][2] += 1
                            // Report the synthetic case even on a standard CI run.
                            // No dictionary contents or editor input are logged.
                            if id < 4 || verbose { print("OTHER", group, language, id, input, word, result) }
                        }
                    }
                }
                print(group, language, stats, "controls", controls)
                #expect(controls == 0)
                #expect(stats.prefix(4).reduce(0) { $0 + $1[2] } == 0)
                #expect(stats[4][1] > 0)
            }
        }
        let tail = try String(contentsOf: root.appendingPathComponent("Data/Evaluation/tail.txt"), encoding: .utf8)
        var changed = 0
        for line in tail.split(separator: "\n") {
            let pair = line.split(separator: " ")
            let lang: InputLanguage = pair.first == "en" ? .english : .russian
            let word = String(pair[1])
            let text = word + " "
            if let edit = planner.completedWord(text, start: 0, cursor: text.utf16.count, source: lang, lexicon: lexicon) {
                changed += 1
                if verbose { print("RARE", word, edit.replacement) }
            }
        }
        print("TAIL-SPELL", changed)
        // The uncommon-form list also contains genuine typos in the source corpus.
        #expect(changed <= 8)
    }
}

