import Foundation
import Testing
@testable import KeySailMac

struct SpellingPreferenceTests {
    @Test func explicitOptInSurvivesReopening() throws {
        let suite = "local.keysail.test." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = SpellingPreferences(defaults: defaults)
        #expect(!preferences.enabled)
        preferences.enabled = true
        let reopened = SpellingPreferences(defaults: defaults)
        #expect(reopened.enabled)
        reopened.enabled = false
        #expect(!preferences.enabled)
    }
}
