import Foundation
import ApplicationServices
import Carbon
import Testing
import KeySailCore
@testable import KeySailMac

@MainActor
struct ChatCapitalizationTests {
    @Test func exactChatPlanner() throws {
        let planner = CapitalizationPlanner()
        let access = try #require(EditorAccess(bundleID: "ru.yandex.desktop.yandex-browser", automatic: true,
            compatibility: .automatic, role: "AXTextArea", subrole: nil, metadata: ["Отправить сообщение"],
            inWebArea: true, editable: true, canSelect: true, canReplace: false, canSetValue: true))
        let lexicon = UserLexicon(base: SystemLexicon(), vocabulary: UserVocabulary())
        for base in ["ну", "привет"] {
            for prefix in ["", "Готово. ", "Готово! ", "Готово? "] {
                for tail in [" ", "\u{a0}"] {
                    let text = prefix + base + tail
                    let value = access.planningSuffix(text)
                    let edit = planner.completedWord(value, start: 0, cursor: value.utf16.count, lexicon: lexicon)
                    #expect(edit?.replacement == base.capitalized)
                    #expect(edit?.span.location == prefix.utf16.count)
                }
            }
        }
        let repeated = "ну ну ну "
        #expect(planner.completedWord(repeated, start: 0, cursor: repeated.utf16.count, lexicon: lexicon) == nil)
    }

    @Test func rawNonbreakingBoundary() {
        for base in ["ну", "привет"] {
            let text = base + "\u{a0}"
            let edit = CapitalizationPlanner().completedWord(text, start: 0, cursor: text.utf16.count,
                                                             lexicon: SystemLexicon())
            #expect(edit?.replacement == base.capitalized)
        }
    }
    private func composer(_ name: String, count: Int = 0, location: Int = 0,
                          length: Int = 0) -> [String: Any] {
        var range = CFRange(location: location, length: length)
        return [kAXRoleAttribute: kAXTextAreaRole, kAXDescriptionAttribute: name,
                kAXNumberOfCharactersAttribute: NSNumber(value: count),
                kAXSelectedTextRangeAttribute: AXValueCreate(.cfRange, &range)!]
    }

    @Test func onlyEmptyIdentifiedChatIsEligible() {
        for app in ["com.apple.safari", "ru.yandex.desktop.yandex-browser", "com.google.chrome"] {
            func allowed(_ values: [String: Any], web: Bool = true, mode: EditorCompatibility = .automatic) -> Bool {
                AccessibleEditor.emptyComposer(values, bundleID: app, web: web, compatibility: mode)
            }
            let chat = composer("Отправить сообщение")
            #expect(allowed(chat))
            #expect(allowed(composer("Send a message")))
            #expect(!allowed(chat, web: false))
            #expect(!allowed(chat, mode: .standard))
            #expect(!allowed(composer("Отправить сообщение", count: 6)))
            #expect(!allowed(composer("Отправить сообщение", location: 2)))
            #expect(!allowed(composer("Отправить сообщение", length: 1)))
            for other in ["", "Поиск", "Message search", "Код подтверждения", "Пароль", "message OTP", "Введите запрос или адрес"] {
                #expect(!allowed(composer(other)))
            }
            for (key, value) in [(kAXSubroleAttribute, kAXSecureTextFieldSubrole as Any),
                                 ("AXProtectedContent", true), ("AXIsSecure", true),
                                 ("AXReadOnly", true), ("AXIsPassword", true),
                                 ("AXDOMClassList", ["password-field"]), ("AXAutocompleteValue", "one-time-code")] {
                var unsafe = chat
                unsafe[key] = value
                #expect(!allowed(unsafe))
            }
            var missing = chat
            missing[kAXNumberOfCharactersAttribute] = nil
            #expect(!allowed(missing))
        }
    }

    @Test func onePhysicalKeyPerMessageAndNoDuplicate() throws {
        for (keys, language, initial) in [
            ([kVK_ANSI_Y, kVK_ANSI_E], InputLanguage.russian, "Н"),
            ([kVK_ANSI_G, kVK_ANSI_H, kVK_ANSI_B, kVK_ANSI_D, kVK_ANSI_T, kVK_ANSI_N], .russian, "П"),
            ([kVK_ANSI_G, kVK_ANSI_H, kVK_ANSI_B, kVK_ANSI_D, kVK_ANSI_T, kVK_ANSI_N], .english, "G")
        ] {
            var gate = FirstLetterTap.Gate()
            for _ in 0..<2 {
                var changes = 0
                for code in keys + [kVK_Space] + keys + [kVK_Space] + keys {
                    guard gate.take(UInt16(code), pid: 7, flags: [], repeating: false) else { continue }
                    let upper = try #require(FirstLetterTap.uppercase(code: UInt16(code), source: language))
                    // Local CGEvent only. Do not post to the OS or any process.
                    let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: UInt16(code), keyDown: true))
                    FirstLetterTap.capitalize(event, with: upper)
                    var size = 0, unit: UInt16 = 0
                    event.keyboardGetUnicodeString(maxStringLength: 1, actualStringLength: &size, unicodeString: &unit)
                    #expect(size == 1 && unit == initial.utf16.first)
                    #expect(event.flags.contains(.maskShift))
                    changes += 1
                }
                #expect(changes == 1)
                let returnIgnored = !gate.take(UInt16(kVK_Return), pid: 7, flags: [], repeating: false)
                #expect(returnIgnored)
            }
        }
    }

    @Test func modifierAndPrefixProtection() throws {
        let code = UInt16(kVK_ANSI_Y)
        for flag: CGEventFlags in [.maskCommand, .maskControl, .maskShift, .maskAlternate, .maskAlphaShift] {
            var gate = FirstLetterTap.Gate()
            let modifiedKeyIgnored = !gate.take(code, pid: 2, flags: flag, repeating: false)
            #expect(modifiedKeyIgnored)
        }
        let letter = try #require(FirstLetterTap.uppercase(code: code, source: .russian))
        #expect(FirstLetterTap.reserved(letter, source: .russian, words: ["ну"], entries: []))
        #expect(FirstLetterTap.reserved(letter, source: .russian, words: ["yes"], entries: []))
        let custom = try #require(UserDictionaryEntry("Ника", kind: .word))
        #expect(FirstLetterTap.reserved(letter, source: .russian, words: [], entries: [custom]))
        #expect(!FirstLetterTap.reserved(letter, source: .russian, words: ["привет"], entries: []))
    }

    @Test func missingBoundaryDoesNotReplayOrQuarantine() {
        var health = BoundaryHealth()
        func witness() -> Bool { health.witness() }
        func expired(_ eligible: Bool = true) -> Bool { health.expired(stillEligible: eligible) }
        #expect(witness())
        #expect(!witness())
        health.observed()
        #expect(!expired())
        #expect(witness())
        #expect(expired())
        #expect(!expired())
        #expect(witness())
        health.observed()
        #expect(!expired())
        #expect(witness())
        #expect(!expired(false))
    }
    @Test func missedFirstBoundaryUsesOnlyOneAdjacentWord() throws {
        let planner = CapitalizationPlanner()
        let lexicon = SystemLexicon()
        for separator in [" ", "\u{a0}"] {
            var document = "ну" + separator + "ну "
            let caret = TextSpan(location: document.utf16.count, length: 0)
            let edit = try #require(planner.missedBoundary(document, boundary: 2...3, lexicon: lexicon))
            var writes = 0
            let outcome = SearchTransaction.run(original: edit.original, replacement: edit.replacement,
                caret: caret, editSpan: edit.span, field: .plain, focused: { true },
                count: { document.utf16.count }, selection: { caret }, text: { _ in document },
                write: { writes += 1; document = $0 }, collapse: { _ in Issue.record("Unexpected selection") },
                settle: { _ in true })
            #expect(outcome == .applied && writes == 1 && document == "Ну" + separator + "ну ")
        }
        #expect(planner.missedBoundary("ну ну ", boundary: 2...3, lexicon: lexicon, exclusions: ["ну"]) == nil)
        #expect(planner.missedBoundary("ну ну ", boundary: 2...3, lexicon: lexicon,
                                       undone: .init(location: 0, length: 2)) == nil)
        #expect(planner.missedBoundary("ну ну ну ", boundary: 2...3, lexicon: lexicon) == nil)
        #expect(planner.missedBoundary("ну ну ", boundary: 5...6, lexicon: lexicon) == nil)
        #expect(planner.missedBoundary("ну\nну ", boundary: 2...3, lexicon: lexicon) == nil)
        #expect(planner.missedBoundary("ну тест1 ", boundary: 2...3, lexicon: lexicon) == nil)
    }
}
