import Foundation
import Testing
import KeySailCore
import KeySailMac

@MainActor
struct SpellingSafetyTests {
    @Test func validWordsAndIdentifiers() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let model = try FrequencyLanguageModel(contentsOf: root.appendingPathComponent("Data/LanguageModel/LanguageModel.json"))
        let planner = SpellingPlanner(model: model)
        let lexicon = UserLexicon(base: SystemLexicon(), vocabulary: UserVocabulary())
        let fixtures: [(InputLanguage, String)] = [
            (.russian, """
            Я ты мы на что нет это мне где кто да ещё её кофе чай врач торт мост май ёлка мёд неё моя туда когда сегодня привет
            Анна Алексей Ольга Максим Илья Сергей Матвей Егор Жанна София Николай Ксения Виктор Любовь Лев Роман Александр
            Москва Красноярск Екатеринбург Красногорск Россия Яндекс Телеграм Санкт-Петербург
            раскладка раскладки раскладке раскладку клавиатура автозамена орфография грамотность опечатка приложение
            разработчик программирование программист алгоритм репозиторий интерфейс проверка исправление подсказка
            команда переводчик настройка настройки текст сообщение отправитель поддержка производительность согласование
            понравилось подождите терпение правильно кажется пожалуйста сумма воскресенье объявление подъезд объединение
            абонент адаптация аккуратно грамматика российский хорошо здравствуйте друг встретиться внимание хороший
            ПРИВЕТ МГУ РФ ООО ИТ ГОСТ №123 почта@example.ru слово42 а_б быстрый-ввод пpивет «Спасибо!» (Пожалуйста)
            """),
            (.english, """
            I it in of on at the be do too to where how hi she his him her may see now tea work duck code cat dog bird
            James Alice Jordan John Kate Steven Mike George Michael Peter Henry Mary Sophia Alex Ivan Anna Roman Vladimir
            London Toronto Paris NewYork Berlin Moscow Russia England California Boston Sydney Washington
            Swift AppKit SwiftUI Xcode macOS Apple iPhone GitHub GitLab Microsoft Telegram Google Chrome ChatGPT OpenAI
            layout keyboard software developer editor spelling autocorrect dictionary dictionaries interface conversation
            programming program application code review keyboard input password credentials login settings permissions
            unusual restaurant friend attached separate receive colour color programme change screen address thanks
            beautiful choice definitely tomorrow opportunity welcome support written writing correct spelling agreement
            HTTPS HTML SQL URL USB API SDK PDF HTTP CSS UTF8 v1.2 foo_bar foo@example.com https://example.com don't well-known KeySail "Hello!" (thanks)
            """)
        ]
        for (language, list) in fixtures {
            var changed = 0
            let words = list.split(whereSeparator: \.isWhitespace)
            let start = ContinuousClock.now
            for token in words {
                let suffix = String(token) + " "
                if let edit = planner.completedWord(suffix, start: 0, cursor: suffix.utf16.count, source: language, lexicon: lexicon) {
                    changed += 1
                    print("CONTROL", token, edit.replacement)
                }
            }
            print("SAFETY", language, words.count, changed, start.duration(to: .now))
            #expect(changed == 0)
        }
    }
}
