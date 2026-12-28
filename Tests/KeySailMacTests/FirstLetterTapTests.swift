import Carbon
import Testing
import KeySailCore
@testable import KeySailMac

@MainActor
struct FirstLetterTapTests {
    @Test
    func physicalRussianEnglishUppercase() {
        #expect(FirstLetterTap.uppercase(code: UInt16(kVK_ANSI_N), source: .english) == "N".utf16.first)
        #expect(FirstLetterTap.uppercase(code: UInt16(kVK_ANSI_N), source: .russian) == "Т".utf16.first)
        #expect(FirstLetterTap.uppercase(code: UInt16(kVK_ANSI_A), source: .russian) == "Ф".utf16.first)
        #expect(FirstLetterTap.uppercase(code: UInt16(kVK_ANSI_Period), source: .russian) == "Ю".utf16.first)
        #expect(FirstLetterTap.uppercase(code: UInt16(kVK_ANSI_Period), source: .english) == nil)
        #expect(FirstLetterTap.uppercase(code: UInt16(kVK_ANSI_1), source: .english) == nil)
        #expect(FirstLetterTap.uppercase(code: UInt16(kVK_Space), source: .russian) == nil)
    }
}
