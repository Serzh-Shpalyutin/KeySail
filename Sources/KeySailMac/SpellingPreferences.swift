import Foundation

/// A launch preference, separate from the current availability of AX or hotkeys.
struct SpellingPreferences {
    private let defaults: UserDefaults
    private let key = "keysail.spelling.enabled.v1"
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    var explicitEnabled: Bool? { defaults.object(forKey: key) as? Bool }
    var enabled: Bool {
        get { defaults.bool(forKey: key) }
        nonmutating set { defaults.set(newValue, forKey: key) }
    }
}

/// Session totals only. Never persist tokens, application IDs, or event history.
public struct SpellingStatistics: Equatable {
    public internal(set) var missed = 0
    public internal(set) var unchanged = 0
    public internal(set) var blocked = 0
    public internal(set) var applied = 0
}
