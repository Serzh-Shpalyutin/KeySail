import Foundation
import KeySailCore

@MainActor
final class TextSubstitutionStore {
    private let defaults: UserDefaults
    private let key = "keysail.textSubstitutions.v1"
    private(set) var rules: [TextSubstitutionRule]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key) {
            let saved = (try? JSONDecoder().decode([TextSubstitutionRule].self, from: data)) ?? []
            var seen = Set<String>()
            rules = Array(saved.compactMap { TextSubstitutionRule($0.trigger, replacement: $0.replacement) }
                .filter { seen.insert($0.id).inserted }.prefix(500))
        } else {
            rules = TextSubstitutionRule.examples
        }
    }

    enum SaveResult: Equatable { case saved, invalid, duplicate, limit }
    func save(_ trigger: String, replacement: String, editing id: String? = nil) -> SaveResult {
        guard let rule = TextSubstitutionRule(trigger, replacement: replacement) else { return .invalid }
        guard !rules.contains(where: { $0.id == rule.id && $0.id != id }) else { return .duplicate }
        if let id, let index = rules.firstIndex(where: { $0.id == id }) {
            rules[index] = rule
        } else {
            guard rules.count < 500 else { return .limit }
            rules.append(rule)
        }
        persist()
        return .saved
    }

    func remove(_ rule: TextSubstitutionRule) {
        rules.removeAll { $0.id == rule.id }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(rules) { defaults.set(data, forKey: key) }
    }
}
