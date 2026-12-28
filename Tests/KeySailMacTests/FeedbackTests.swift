import Foundation
import AVFoundation
import Testing
import KeySailCore
@testable import KeySailMac

@MainActor
struct FeedbackTests {
    @Test func oneSoundForFirstLetterEarlyAndBoundaryOfSameWord() {
        var gate = WordFeedbackGate<String>()
        let claim1 = gate.claim("field1", span: .init(location: 0, length: 1))
        #expect(claim1)
        gate.nextLetter()
        let claim2 = gate.claim("field1", span: .init(location: 0, length: 3))
        #expect(!claim2)
        gate.nextLetter()
        gate.boundary()
        let claim3 = gate.claim("field1", span: .init(location: 0, length: 6))
        #expect(!claim3)
        gate.nextLetter()
        let claim4 = gate.claim("field1", span: .init(location: 7, length: 4))
        #expect(claim4)
        let claim5 = gate.claim("field1", span: .init(location: 7, length: 7))
        #expect(!claim5)
        let claim6 = gate.claim("field2", span: .init(location: 7, length: 4))
        #expect(claim6)
        gate.reset()
        let claim7 = gate.claim("field2", span: .init(location: 7, length: 4))
        #expect(claim7)
    }

    @Test func distinctFastWordsAndExplicitResetRemainAudible() {
        var gate = WordFeedbackGate<Int>()
        let claim8 = gate.claim(1, span: .init(location: 0, length: 2))
        #expect(claim8)
        let claim9 = gate.claim(1, span: .init(location: 3, length: 2))
        #expect(claim9)
        let claim10 = gate.claim(1, span: .init(location: 6, length: 2))
        #expect(claim10)
        gate.boundary(); gate.nextLetter()
        let claim11 = gate.claim(1, span: .init(location: 6, length: 2))
        #expect(claim11)
    }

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
