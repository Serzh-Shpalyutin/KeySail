import Foundation
import AVFoundation
import Testing
@testable import KeySailMac

@MainActor
struct FeedbackTests {
    @Test func soundPreferenceDefaultsOnAndPersistsMute() {
        let suite = "KeySail.Feedback.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = FeedbackPreferences(defaults: defaults)
        #expect(prefs.enabled)
        prefs.enabled = false
        #expect(!FeedbackPreferences(defaults: defaults).enabled)
        prefs.enabled = true
        #expect(FeedbackPreferences(defaults: defaults).enabled)
    }

    @Test func originalSoundIsShortAndDecodable() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Data/Sounds/Correction.wav")
        let file = try AVAudioFile(forReading: url)
        #expect(file.fileFormat.channelCount == 1)
        let duration = Double(file.length) / file.fileFormat.sampleRate
        #expect((0.12...0.18).contains(duration))
    }
}
