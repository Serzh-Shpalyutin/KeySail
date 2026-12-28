import Testing
import KeySailCore

struct TranslationEditTests {
    @Test
    func languageAndSelectionSafety() throws {
        let planner = TranslationEditPlanner()
        #expect(planner.sourceLanguage("Hello, my friend!") == .english)
        #expect(planner.sourceLanguage("Добрый день!") == .russian)
        #expect(planner.sourceLanguage("Я работаю над KeySail каждый день") == .russian)
        #expect(planner.sourceLanguage("Hello мир") == nil)
        #expect(planner.sourceLanguage("123 😃") == nil)
        #expect(planner.sourceLanguage("你好") == nil)
        #expect(planner.sourceLanguage(String(repeating: "a", count: 2001)) == nil)
        let text = "Good morning!"
        let span = TextSpan(location: 7, length: text.utf16.count)
        let edit = try #require(planner.edit(original: text, translated: "Доброе утро!", span: span, source: .english))
        #expect(edit.original == text)
        #expect(edit.replacement == "Доброе утро!")
        #expect(edit.target == .russian)
        #expect(edit.replacementSpan.location == span.location)
        #expect(planner.edit(original: text, translated: "", span: span, source: .english) == nil)
        #expect(planner.edit(original: text, translated: text, span: span, source: .english) == nil)
        #expect(planner.edit(original: text, translated: "Да", span: span, source: .russian) == nil)
        #expect(planner.edit(original: text, translated: "Да", span: .init(location: 7, length: 1), source: .english) == nil)
    }
}
