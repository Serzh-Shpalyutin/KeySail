import Foundation

/// The ordinary application-focused element remains the preferred source.
/// If a renderer omits it, only a focus explicitly reported by macOS or the
/// active window can be used. No search of children, text, or cached fields.
@MainActor
enum CodexFocusRecovery {
    // Exact hosts only. Other browsers keep their established focus behavior.
    static func supportsExplicitFallback(_ bundle: String) -> Bool {
        ["com.openai.codex", "ru.yandex.desktop.yandex-browser"].contains(bundle.lowercased())
    }

    static func choose<Element>(active: () -> Bool, system: () -> Element?,
                                focusedWindow: () -> Element?, focusedIn: (Element) -> Element?,
                                owns: (Element) -> Bool, isFocused: (Element) -> Bool) -> Element? {
        guard active() else { return nil }
        if let field = system(), owns(field), isFocused(field), active() { return field }
        guard active(), let window = focusedWindow(), owns(window),
              let field = focusedIn(window), owns(field), isFocused(field), active() else { return nil }
        return field
    }

    /// The only non-host owner admitted is a direct child with the exact
    /// renderer bundle identifier physically nested inside that host bundle.
    /// A similarly named app or a separately launched renderer does not pass.
    static func rendererBelongsToHost(host: URL, renderer: URL, bundleID: String?, parent: Int32, expectedParent: Int32) -> Bool {
        guard bundleID == "com.openai.codex.helper.renderer", parent == expectedParent else { return false }
        let prefix = host.standardizedFileURL.resolvingSymlinksInPath().pathComponents + ["Contents", "Frameworks"]
        let child = renderer.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        guard child.starts(with: prefix), child.count > prefix.count, child.contains("Helpers"),
              renderer.pathExtension == "app" else { return false }
        return true
    }

    /// Prefer the Electron-specific hint, then the documented CEF hint.
    /// Never issue more than one successful request and never write an
    /// unadvertised / non-settable attribute.
    static func requestAccessibility(active: () -> Bool, canSet: (String) -> Bool,
                                     enabled: (String) -> Bool, enable: (String) -> Bool) -> String {
        var results: [String] = []
        for hint in ["AXManualAccessibility", "AXEnhancedUserInterface"] {
            guard active() else { return "фокус изменился" }
            guard canSet(hint) else { results.append(hint + " unsupported"); continue }
            if enabled(hint) { results.append(hint + " already enabled"); break }
            guard active() else { return "фокус изменился" }
            if enable(hint) { results.append(hint + " enabled"); break }
            results.append(hint + " failed")
        }
        return results.joined(separator: "; ")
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
