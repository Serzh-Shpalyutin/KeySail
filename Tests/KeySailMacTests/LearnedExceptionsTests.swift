import Foundation
import Testing
import KeySailCore
@testable import KeySailMac

@MainActor
struct LearnedExceptionsTests {
    @Test
    func optInPersistenceAndReset() throws {
        let suite = "local.keysail.test." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let memory = LearnedExceptions(defaults: defaults)
        #expect(!memory.enabled)
        memory.record(original: "ghbdtn", source: .english)
        #expect(memory.count == 0)
        memory.enabled = true
        memory.record(original: "Ghbdtn", source: .english)
        memory.record(original: "ghbdtn", source: .english)
        memory.record(original: "mixed123", source: .english)
        memory.record(original: "z", source: .english)
        #expect(memory.count == 1)
        #expect(memory.words(in: .english) == ["ghbdtn"])
        #expect(memory.words(in: .russian).isEmpty)
        let reopened = LearnedExceptions(defaults: defaults)
        #expect(reopened.enabled)
        #expect(reopened.words(in: .english) == ["ghbdtn"])
        reopened.enabled = false
        reopened.record(original: "rfr", source: .english)
        #expect(reopened.count == 1)
        reopened.reset()
        #expect(reopened.count == 0)
    }
}
