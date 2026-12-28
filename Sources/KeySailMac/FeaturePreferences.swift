import Foundation
import KeySailCore

/// User-selected modes, independent of temporary system availability.
/// No input, application history or text is stored here.
struct FeaturePreferences {
    private let defaults: UserDefaults
    private let key = "keysail.features.enabled.v1"
    static let initial: Set<AppFeature> = [.manualLayout, .layout, .early, .spelling, .capitalization]

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var saved: Set<AppFeature>? {
        guard let raw = defaults.stringArray(forKey: key) else { return nil }
        return Self.normalized(Set(raw.compactMap(AppFeature.init(rawValue:))))
    }

    /// The caller invokes this only after accessibility authorization.
    /// A saved empty set is distinct from an uninitialized installation.
    func initialize(legacySpelling: Bool? = nil) -> Set<AppFeature> {
        if let saved { return saved }
        var selection = Self.initial
        if let legacySpelling, !legacySpelling { selection.remove(.spelling) }
        save(selection)
        return selection
    }

    func save(_ selection: Set<AppFeature>) {
        defaults.set(Self.normalized(selection).map(\.rawValue).sorted(), forKey: key)
    }

    func set(_ feature: AppFeature, enabled: Bool) {
        var selection = saved ?? Self.initial
        if enabled {
            selection.insert(feature)
            selection.insert(.manualLayout)
        } else if feature == .manualLayout {
            selection.removeAll()
        } else {
            selection.remove(feature)
            if feature == .layout { selection.remove(.early) }
        }
        save(selection)
    }

    private static func normalized(_ selection: Set<AppFeature>) -> Set<AppFeature> {
        var result = selection
        if !result.contains(.layout) { result.remove(.early) }
        if !result.isEmpty { result.insert(.manualLayout) }
        return result
    }
}
