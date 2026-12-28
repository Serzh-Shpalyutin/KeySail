import Foundation
import KeySailCore

/// Desired features survive a temporary pause, missing permission and a
/// failed registration. Nil defaults isolate fixture controllers from disk.
@MainActor
final class FeatureState {
    private let preferences: FeaturePreferences?
    private let pause: PausePreferences?
    private let spelling: SpellingPreferences?
    private var restoring = false
    var suspending = false
    var desired: Set<AppFeature>? { preferences?.saved }
    var persistent: Bool { preferences != nil }
    private(set) var pausedSelection: Set<AppFeature> = []
    private var timer: Task<Void, Never>?

    init(defaults: UserDefaults?) {
        preferences = defaults.map(FeaturePreferences.init)
        pause = defaults.map(PausePreferences.init)
        spelling = defaults.map(SpellingPreferences.init)
    }

    func record(_ feature: AppFeature, enabled: Bool) {
        guard !restoring, !suspending else { return }
        if feature == .spelling || (feature == .manualLayout && !enabled) { spelling?.enabled = enabled }
        preferences?.set(feature, enabled: enabled)
    }

    func restore(trusted: Bool, paused: Bool, activate: (Set<AppFeature>) -> Void) {
        guard trusted, !paused, !restoring, !suspending, let preferences else { return }
        restoring = true
        defer { restoring = false }
        let desired = preferences.initialize(legacySpelling: spelling?.explicitEnabled)
        activate(desired)
    }

    func savedDeadline() -> Date? {
        guard let deadline = pause?.deadline() else { return nil }
        pausedSelection = preferences?.saved ?? []
        return deadline
    }

    func pause(until deadline: Date, runtime: Set<AppFeature>, alreadyPaused: Bool) {
        if !alreadyPaused { pausedSelection = preferences?.saved ?? runtime }
        pause?.save(deadline)
    }

    func resume() -> Set<AppFeature> {
        timer?.cancel()
        timer = nil
        pause?.save(nil)
        defer { pausedSelection = [] }
        return pausedSelection
    }

    func schedule(until deadline: Date, resume: @escaping () -> Void) {
        timer?.cancel()
        timer = Task {
            while !Task.isCancelled {
                let seconds = min(60, deadline.timeIntervalSinceNow)
                guard seconds > 0 else { resume(); return }
                do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            }
        }
    }

    isolated deinit { timer?.cancel() }
}
