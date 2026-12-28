import Foundation
import KeySailCore

@MainActor
final class AppExceptionStore {
    private let defaults: UserDefaults
    private let rulesKey = "keysail.appExceptions.v1"
    private(set) var entries: [AppException]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: rulesKey) {
            let saved = (try? JSONDecoder().decode([AppException].self, from: data)) ?? []
            var seen = Set<String>()
            entries = Array(saved.compactMap { AppException(bundleID: $0.bundleID, name: $0.name, disabled: $0.disabled, compatibility: $0.compatibility) }
                .filter { seen.insert($0.id).inserted }.prefix(500))
        } else {
            entries = AppException.defaults
        }
    }

    @discardableResult
    func add(bundleID: String, name: String) -> String? {
        guard let entry = AppException(bundleID: bundleID, name: name, disabled: Set(AppFeature.allCases)),
              !ApplicationPolicy.hardBlocked(entry.id) else { return nil }
        if entries.contains(where: { $0.id == entry.id }) { return entry.id }
        guard entries.count < 500 else { return nil }
        entries.append(entry)
        save()
        return entry.id
    }

    func setDisabled(_ set: Set<AppFeature>, for id: String) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[i].disabled = set
        save()
    }

    func setCompatibility(_ mode: EditorCompatibility, for id: String) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[i].compatibility = mode
        save()
    }

    func remove(_ id: String) {
        entries.removeAll { $0.id == id }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: rulesKey) }
    }
}
