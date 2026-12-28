import Foundation
import Testing
import KeySailCore
@testable import KeySailMac

@MainActor
struct FeaturePreferenceTests {
    private func withDefaults(_ body: (UserDefaults) -> Void) {
        let suite = "KeySail.FeaturePreferences.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        body(defaults)
    }

    @Test func firstLaunchEnablesCoreOnly() {
        withDefaults { defaults in
            let prefs = FeaturePreferences(defaults: defaults)
            #expect(prefs.saved == nil)
            #expect(prefs.initialize() == [.manualLayout, .layout, .early, .spelling, .capitalization])
            #expect(!prefs.saved!.contains(.substitution))
            #expect(!prefs.saved!.contains(.translation))
            #expect(!prefs.saved!.contains(.caseChange))
            #expect(FeaturePreferences(defaults: defaults).saved == prefs.saved)
        }
    }

    @Test func everyToggleAndExplicitAllOffSurviveRestart() {
        withDefaults { defaults in
            let prefs = FeaturePreferences(defaults: defaults)
            _ = prefs.initialize()
            for feature in AppFeature.allCases { prefs.set(feature, enabled: true) }
            #expect(prefs.saved == Set(AppFeature.allCases))
            prefs.set(.spelling, enabled: false)
            prefs.set(.layout, enabled: false)
            let reopened = FeaturePreferences(defaults: defaults)
            #expect(reopened.initialize() == [.manualLayout, .capitalization, .substitution, .caseChange, .translation])
            prefs.set(.manualLayout, enabled: false)
            #expect(FeaturePreferences(defaults: defaults).initialize() == [])
        }
    }

    @Test func legacySpellingChoiceAndUnavailableModeAreNotOverwritten() {
        withDefaults { defaults in
            let prefs = FeaturePreferences(defaults: defaults)
            #expect(!prefs.initialize(legacySpelling: false).contains(.spelling))
            prefs.set(.translation, enabled: true)
            // Relaunch during a missing hotkey/permission does not save runtime defaults.
            let restored = FeaturePreferences(defaults: defaults)
            #expect(restored.initialize(legacySpelling: true).contains(.translation))
            #expect(!restored.saved!.contains(.spelling))
        }
    }

    @Test func missingPermissionRestorationAndTeardownDoNotChangePreferences() {
        withDefaults { defaults in
            let state = FeatureState(defaults: defaults)
            let prefs = FeaturePreferences(defaults: defaults)
            state.restore(trusted: false, paused: false) { _ in Issue.record("Access missing") }
            #expect(prefs.saved == nil)
            state.restore(trusted: true, paused: false) { desired in
                #expect(desired == FeaturePreferences.initial)
                state.record(.layout, enabled: false)
                state.restore(trusted: true, paused: false) { _ in Issue.record("Recursive activation") }
            }
            state.suspending = true
            state.record(.manualLayout, enabled: false)
            state.suspending = false
            state.pause(until: Date().addingTimeInterval(60), runtime: [], alreadyPaused: false)
            state.restore(trusted: true, paused: true) { _ in Issue.record("Paused") }
            let previous = state.resume()
            #expect(previous == FeaturePreferences.initial && prefs.saved == previous)
        }
    }
}
