import AppKit
import ApplicationServices
import KeySailCore

/// Group automatic feedback by overlapping ranges only. The first key
/// claims a range synchronously but cannot run audio inside the event tap.
@MainActor
final class FeedbackService {
    private let feedbackPreferences = FeedbackPreferences()
    private var correctionFeedback: CorrectionFeedback?
    private var successfulFeedback: @MainActor () -> Void = {}
    private struct FeedbackField: Equatable {
        let pid: pid_t
        let field: AXUIElement
        static func == (lhs: Self, rhs: Self) -> Bool { lhs.pid == rhs.pid && CFEqual(lhs.field, rhs.field) }
    }
    private var wordFeedback = WordFeedbackGate<FeedbackField>()
    private var enabled = true
    private var generation = 0

    init(onSuccessfulEdit: @escaping @MainActor () -> Void) {
        successfulFeedback = onSuccessfulEdit
    }

    var available: Bool { correctionFeedback?.available == true }

    func load() -> Bool {
        enabled = feedbackPreferences.enabled
        let player = CorrectionFeedback()
        correctionFeedback = player
        successfulFeedback = { [weak player] in player?.play() }
        return enabled
    }

    func setEnabled(_ value: Bool, persist: Bool) {
        enabled = value
        reset()
        if persist { feedbackPreferences.enabled = value }
        if !value { stop() }
    }

    func preview() { correctionFeedback?.play() }
    func stop() { generation &+= 1; correctionFeedback?.stop() }
    func reset() { wordFeedback.reset() }
    func boundary() { wordFeedback.boundary() }
    func nextLetter() { wordFeedback.nextLetter() }

    func automatic(pid: pid_t, field: AXUIElement, span: TextSpan, deferred: Bool = false) {
        guard enabled, wordFeedback.claim(.init(pid: pid, field: field), span: span) else { return }
        guard deferred else { successfulFeedback(); return }
        let current = generation
        Task { [weak self] in
            guard let self, enabled, current == generation else { return }
            successfulFeedback()
        }
    }

    func explicit() {
        reset()
        if enabled { successfulFeedback() }
    }
}
