import Foundation
import KeySailCore

/// User-authored dictionary and exceptions, independent of learned undo memory.
@MainActor
final class UserDictionaryStore {
    private let defaults: UserDefaults
    private let key = "keysail.userDictionary.v1"
    private(set) var entries: [UserDictionaryEntry]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.data(forKey: key).flatMap {
            try? JSONDecoder().decode([UserDictionaryEntry].self, from: $0)
        } ?? []
        var ids = Set<String>()
        entries = saved.compactMap { UserDictionaryEntry($0.text, kind: $0.kind) }
            .filter { ids.insert($0.id).inserted }
        entries = Array(entries.prefix(2000))
    }

    enum AddResult: Equatable { case added, invalid, duplicate, limit }
    func add(_ text: String, kind: UserDictionaryEntry.Kind) -> AddResult {
        guard let entry = UserDictionaryEntry(text, kind: kind) else { return .invalid }
        guard !entries.contains(where: { $0.id == entry.id }) else { return .duplicate }
        guard entries.count < 2000 else { return .limit }
        entries.append(entry)
        save()
        return .added
    }

    func remove(_ entry: UserDictionaryEntry) {
        entries.removeAll { $0.id == entry.id }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: key) }
    }
}

