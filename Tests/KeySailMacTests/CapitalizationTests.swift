import Foundation
import Testing
@testable import KeySailCore
import KeySailMac

@MainActor
struct CapitalizationTests {
    @Test
    func punctuationAndSafety() {
        let planner = CapitalizationPlanner()
        let lexicon = SystemLexicon()
        for (text, expected) in [
            ("конец. начало ", "Начало"), ("конец, Начало ", "начало"),
            ("Привет! как ", "Как"), ("Почему? потому ", "Потому"),
            ("Done. hello ", "Hello"), ("Done, Then ", "then"),
            ("Done; however ", ""), ("Done; However ", "however"),
            ("hello ", "Hello"), ("привет ", "Привет"),
            ("Готово. «начало» ", "Начало"), ("Готово, Я ", "я"),
            ("Done, James ", ""), ("Я встретил, Сергей ", ""),
            ("Done, May ", ""), ("Done, I ", ""), ("API ", ""),
            ("Done. API ", ""), ("Done. iPhone ", ""), ("Done. foo@example.com ", ""),
            ("Dr. smith ", ""), ("ул. ленина ", ""), ("A. test ", ""),
            ("3. world ", ""), ("etc. hello ", ""), ("maybe... hello ", ""),
            ("привет мир ", ""), ("Done. Hello ", ""), ("Done. hello  ", ""),
            ("Done: «Hello» ", ""), ("Done. hello123 ", "")
        ] {
            let edit = planner.completedWord(text, start: 0, cursor: text.utf16.count, lexicon: lexicon)
            #expect((edit?.replacement ?? "") == expected, "\(text)")
            if let edit {
                #expect((text as NSString).substring(with: NSRange(location: edit.span.location, length: edit.span.length)) == edit.original)
                #expect(edit.span.length == edit.replacementSpan.length)
            }
        }
        let chat = "теперь "
        #expect(planner.completedWord(chat, start: 0, cursor: chat.utf16.count,
                                     lexicon: lexicon, capitalizeAtStart: false) == nil)
        let afterPeriod = "Готово. теперь "
        #expect(planner.completedWord(afterPeriod, start: 0, cursor: afterPeriod.utf16.count,
                                     lexicon: lexicon, capitalizeAtStart: false)?.replacement == "Теперь")
        let text = "Done. hello "
        #expect(planner.completedWord(text, start: 0, cursor: text.utf16.count, lexicon: lexicon, exclusions: ["hello"]) == nil)
        #expect(planner.completedWord(text, start: 0, cursor: text.utf16.count, lexicon: lexicon, undone: TextSpan(location: 6, length: 5)) == nil)
        #expect(planner.completedWord("hello ", start: 20, cursor: 26, lexicon: lexicon) == nil)
    }

    @Test
    func spotlightInitialCapitalDoesNotTouchLaterWords() {
        let planner = CapitalizationPlanner()
        let lexicon = SystemLexicon()
        let full = ManualEdit(span: .init(location: 0, length: 4), original: "туув", replacement: "need", target: .english)
        #expect(planner.queryStart(full, lexicon: lexicon).replacement == "Need")
        let partial = ManualEdit(span: .init(location: 0, length: 3), original: "туу", replacement: "nee", target: .english)
        #expect(planner.queryStart(partial, lexicon: lexicon).replacement == "Nee")
        let russian = ManualEdit(span: .init(location: 0, length: 6), original: "ghbdtn", replacement: "привет", target: .russian)
        #expect(planner.queryStart(russian, lexicon: lexicon).replacement == "Привет")
        #expect(planner.queryStart(full, lexicon: lexicon, exclusions: ["need"]) == full)
        let later = ManualEdit(span: .init(location: 6, length: 4), original: "туув", replacement: "need", target: .english)
        #expect(planner.queryStart(later, lexicon: lexicon) == later)
        let styled = ManualEdit(span: .init(location: 0, length: 6), original: "шЗрщту", replacement: "iPhone", target: .english)
        #expect(planner.queryStart(styled, lexicon: lexicon) == styled)
    }

    @Test
    func combinesExistingEdit() {
        let planner = CapitalizationPlanner()
        let lexicon = SystemLexicon()
        let text = "Готово. ghbdtn "
        let edit = ManualEdit(span: TextSpan(location: 8, length: 6), original: "ghbdtn", replacement: "привет", target: .russian)
        let result = planner.completedWord(text, start: 0, cursor: text.utf16.count, lexicon: lexicon, priorEdit: edit)
        #expect(result?.original == "ghbdtn")
        #expect(result?.replacement == "Привет")
        #expect(result?.span == edit.span)
        let typo = "Done. helllo "
        let spelling = ManualEdit(span: TextSpan(location: 6, length: 6), original: "helllo", replacement: "hello", target: .english)
        #expect(planner.completedWord(typo, start: 0, cursor: typo.utf16.count, lexicon: lexicon, priorEdit: spelling)?.replacement == "Hello")
    }
}
