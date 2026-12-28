import Testing
@testable import KeySailCore
import Foundation

struct VerifiedKeyboardSuffixTests {
    @Test func exactSuffixAndPhysicalSelection() {
        let old = "туув ", new = "need ", prefix = "hi "
        var value = prefix + old
        let span = TextSpan(location: prefix.utf16.count, length: old.utf16.count)
        let end = TextSpan(location: value.utf16.count, length: 0)
        var caret = end, writes = 0
        let result = VerifiedKeyboardSuffix.run(old: old, new: new, span: span, caret: end,
            focused: { true }, count: { value.utf16.count }, selection: { caret },
            read: { s in (value as NSString).substring(with: NSRange(location: s.location, length: s.length)) },
            select: { caret = span; return true },
            replace: { writes += 1; value = prefix + new; caret = end; return true },
            collapse: { caret = end; return true }, settle: { _ in true })
        #expect(result == .applied && value == "hi need " && writes == 1 && caret == end)
    }
    @Test func delayedPartialSelectionAndBrowserNBSP() {
        let span = TextSpan(location: 0, length: 5), end = TextSpan(location: 5, length: 0)
        var value = "туув\u{00a0}", caret = end, writes = 0, ticks = 0
        var stages: [VerifiedKeyboardSuffix.Stage] = []
        let result = VerifiedKeyboardSuffix.run(old: "туув\u{00a0}", new: "need\u{00a0}", span: span, caret: end,
            focused: { true }, count: { value.utf16.count }, selection: { caret },
            read: { s in (value as NSString).substring(with: NSRange(location: s.location, length: s.length)) },
            select: { caret = .init(location: 4, length: 1); return true },
            replace: { writes += 1; value = "need "; caret = end; return true },
            collapse: { caret = end; return true }, settle: { _ in
                ticks += 1
                if ticks == 2 { caret = .init(location: 2, length: 3) }
                if ticks == 3 { caret = span }
                return true
            }, trace: { stages.append($0) })
        #expect(result == .applied && value == "need " && writes == 1 && stages.last == .confirmed)
    }

    @Test func lostSelectionNeverWrites() {
        let old = "туув", new = "need"
        let span = TextSpan(location: 0, length: 4), end = TextSpan(location: 4, length: 0)
        var caret = end, w = 0
        let result = VerifiedKeyboardSuffix.run(old: old, new: new, span: span, caret: end,
            focused: { true }, count: { 4 }, selection: { caret }, read: { _ in old },
            select: { caret = span; return true }, replace: { w += 1; return true },
            collapse: { caret = end; return true }, settle: { ms in if ms == 3 { caret = end }; return true })
        #expect(result != .applied && w == 0 && caret == end)
    }
    @Test func rejectedWriteRestoresAndNextEditCanPass() {
        let span = TextSpan(location: 0, length: 4), end = TextSpan(location: 4, length: 0)
        var value = "туув", caret = end, writes = 0
        for accepted in [false, true] {
            let result = VerifiedKeyboardSuffix.run(old: "туув", new: "need", span: span, caret: end,
                focused: { true }, count: { 4 }, selection: { caret }, read: { _ in value },
                select: { caret = span; return true }, replace: { writes += 1; if accepted { value = "need"; caret = end }; return true },
                collapse: { caret = end; return true }, settle: { _ in true })
            #expect(result == (accepted ? .applied : .unsupported))
            #expect(caret == end)
        }
        #expect(value == "need" && writes == 2)
    }
    @Test func exactPhysicalPunctuationKeysDoNotPermitArbitraryBracketEdits() {
        func eligible(_ old: String, _ new: String) -> Bool {
            VerifiedKeyboardSuffix.eligible(old: old, new: new, span: .init(location: 0, length: old.utf16.count), caret: .init(location: old.utf16.count, length: 0))
        }
        #expect(eligible("[jnz ", "Хотя "))
        #expect(eligible("[jxe", "хочу"))
        #expect(eligible("[jhjij, ", "Хорошо, "))
        #expect(eligible("{jnz", "Хотя"))
        #expect(!eligible("[hello] ", "привет "))
        #expect(!eligible("[abc]", "тест"))
        #expect(!eligible("abc", "[test]"))
        #expect(!eligible("https://[jnz", "хотя"))
        #expect(!eligible("[jnz ", "другое "))
    }

    @Test func unsafeSuffixAndSensitiveFieldsRejected() {
        for original in ["abc123", "secret@example.com", "a\nb", "😀", String(repeating: "a", count: 41)] {
            #expect(!VerifiedKeyboardSuffix.eligible(old: original, new: "тест", span: .init(location: 0, length: original.utf16.count), caret: .init(location: original.utf16.count, length: 0)))
        }
        let browser = EditorAccess(bundleID: "com.google.chrome", automatic: true, compatibility: .automatic,
            role: "AXTextArea", subrole: nil, metadata: ["Message"], inWebArea: true,
            editable: true, canSelect: false, canReplace: false)
        #expect(browser?.verifiedKeyboardSuffix == true)
        let protected = EditorAccess(bundleID: "com.google.chrome", automatic: true, compatibility: .automatic,
            role: "AXTextArea", subrole: "AXSecureTextField", metadata: ["Message"], inWebArea: true,
            editable: true, canSelect: false, canReplace: false)
        #expect(protected == nil)
    }
}
