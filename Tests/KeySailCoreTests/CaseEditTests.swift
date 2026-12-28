import Testing
import KeySailCore

struct CaseEditTests {
    @Test
    func convertsSelectedTextAndPreservesLayout() throws {
        let planner = CaseEditPlanner()
        for (original, expected) in [
            ("слово", "СЛОВО"), ("СЛОВО", "слово"), ("Hello, мир!", "HELLO, МИР!"),
            ("ДОБРЫЙ ДЕНЬ!\nHELLO 123 😀", "добрый день!\nhello 123 😀"),
            ("Ёжик", "ЁЖИК"), ("straße", "STRASSE"), ("я", "Я"), ("Я", "я")
        ] {
            let span = TextSpan(location: 12, length: original.utf16.count)
            let edit = try #require(planner.selected(original, span: span, layout: .russian))
            #expect(edit.original == original)
            #expect(edit.replacement == expected)
            #expect(edit.span == span)
            #expect(edit.replacementSpan.location == span.location)
            #expect(edit.replacementSpan.length == expected.utf16.count)
            #expect(edit.target == .russian)
        }
        for original in ["", " 123 ! 😀 ", "你好", String(repeating: "abc", count: 1000)] {
            #expect(planner.selected(original, span: .init(location: 0, length: original.utf16.count), layout: .english) == nil)
        }
        #expect(planner.selected("hello", span: .init(location: 0, length: 1), layout: .english) == nil)
    }
}
