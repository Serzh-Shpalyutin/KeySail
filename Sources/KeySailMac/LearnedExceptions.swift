import Foundation
import KeySailCore

/// Optional local exception memory. Only successfully undone automatic
/// corrections are added by the controller; never save sentences or key events.
@MainActor
final class LearnedExceptions {
    private let defaults: UserDefaults
    private let key = "keysail.learnedExceptions.v1"
    private let enabledKey = "keysail.learnOnUndo.v1"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    var enabled: Bool {
        get { defaults.bool(forKey: enabledKey) }
        set { defaults.set(newValue, forKey: enabledKey) }
    }
    private var entries: [String: [String]] {
        defaults.dictionary(forKey: key) as? [String: [String]] ?? [:]
    }
    var count: Int { entries.values.reduce(0) { $0 + $1.count } }
    func words(in source: InputLanguage) -> Set<String> { Set(entries[source.rawValue] ?? []) }

    func record(original: String, source: InputLanguage) {
        guard enabled, (2...32).contains(original.count),
              LayoutConverter().convert(original, from: source) != nil
                || UserDictionaryEntry(original, kind: .word)?.language == source else { return }
        var all = entries
        let word = original.lowercased()
        var list = all[source.rawValue] ?? []
        guard !list.contains(word) else { return }
        list.append(word)
        // Bounded per-language memory, no timestamps or other context.
        if list.count > 500 { list.removeFirst(list.count - 500) }
        all[source.rawValue] = list
        defaults.set(all, forKey: key)
    }
    func reset() { defaults.removeObject(forKey: key) }
}
