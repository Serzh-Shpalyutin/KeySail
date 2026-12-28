import Foundation

/// The ordinary application-focused element remains the preferred source.
/// If a renderer omits it, only a focus explicitly reported by macOS or the
/// active window can be used. No search of children, text, or cached fields.
@MainActor
enum CodexFocusRecovery {
    static func choose<Element>(active: () -> Bool, system: () -> Element?,
                                focusedWindow: () -> Element?, focusedIn: (Element) -> Element?,
                                owns: (Element) -> Bool, isFocused: (Element) -> Bool) -> Element? {
        guard active() else { return nil }
        if let field = system(), owns(field), isFocused(field), active() { return field }
        guard active(), let window = focusedWindow(), owns(window),
              let field = focusedIn(window), owns(field), isFocused(field), active() else { return nil }
        return field
    }

    /// One activation request per current process. No retries on each key,
    /// no persisted application history, and no general focus guessing.
    struct ActivationGate {
        private var attempted: Int32?
        mutating func take(_ pid: Int32) -> Bool {
            guard attempted != pid else { return false }
            attempted = pid
            return true
        }
    }
}
