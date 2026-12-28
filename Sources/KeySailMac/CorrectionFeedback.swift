import AVFoundation
import Foundation
import KeySailCore

/// A separate local preference: no microphone, system volume change, or history.
struct FeedbackPreferences {
    private let defaults: UserDefaults
    private let key = "keysail.feedback.sound.v1"
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    var enabled: Bool {
        get { (defaults.object(forKey: key) as? Bool) ?? true }
        nonmutating set { defaults.set(newValue, forKey: key) }
    }
}

/// The same physical word can receive a first-letter change, early layout
/// correction and a boundary correction. Own one notification for overlapping
/// ranges in the same editor until the user moves to a new word. No text is
/// kept, and a different word does not have to wait for the sound to finish.
struct WordFeedbackGate<Identity: Equatable> {
    private var last: (identity: Identity, span: TextSpan)?
    private var boundarySeen = false

    mutating func claim(_ identity: Identity, span: TextSpan) -> Bool {
        guard span.location >= 0, span.length > 0, span.location <= Int.max - span.length else { return true }
        if let old = last, old.identity == identity,
           old.span.location < span.location + span.length,
           span.location < old.span.location + old.span.length {
            let start = min(old.span.location, span.location)
            let end = max(old.span.location + old.span.length, span.location + span.length)
            last = (identity, .init(location: start, length: end - start))
            return false
        }
        last = (identity, span)
        return true
    }

    mutating func boundary() { boundarySeen = true }
    mutating func nextLetter() {
        if boundarySeen { reset() }
    }
    mutating func reset() { last = nil; boundarySeen = false }
}

/// Preloaded, short original sound. A small voice pool prevents playback
/// from blocking the input event handler or cutting off nearby corrections.
@MainActor
final class CorrectionFeedback {
    private var players: [AVAudioPlayer] = []
    private var next = 0

    init(url: URL? = Bundle.main.url(forResource: "Correction", withExtension: "wav")) {
        guard let url else { return }
        for _ in 0..<3 {
            guard let player = try? AVAudioPlayer(contentsOf: url) else { break }
            player.volume = 1.0 // Remaining gain is baked into the resource to stay within the player limit.
            player.prepareToPlay()
            players.append(player)
        }
    }

    var available: Bool { !players.isEmpty }
    func play() {
        guard !players.isEmpty else { return }
        let index = players.firstIndex { !$0.isPlaying } ?? next
        let player = players[index]
        if player.isPlaying { player.stop() }
        player.currentTime = 0
        player.play()
        next = (index + 1) % players.count
    }

    func stop() {
        for player in players { player.stop(); player.currentTime = 0 }
    }
}
