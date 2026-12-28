import Carbon
import KeySailCore

/// Select only familiar installed layout IDs, never install or enable sources.
/// This adapter is invoked after a successful explicit manual conversion.
@MainActor
enum InputSourceController {
    struct Change {
        let before: String
        let after: String
    }

    private static let english = ["com.apple.keylayout.ABC", "com.apple.keylayout.US"]
    private static let russian = ["com.apple.keylayout.Russian", "com.apple.keylayout.RussianWin"]

    static func selectedID() -> String? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
        return id(source)
    }

    static func selectedLanguage() -> InputLanguage? {
        guard let current = selectedID() else { return nil }
        if english.contains(current) { return .english }
        if russian.contains(current) { return .russian }
        return nil
    }

    static func select(_ target: InputLanguage) -> Change? {
        guard let before = selectedID() else { return nil }
        let targets = target == .english ? english : russian
        if targets.contains(before) { return nil }
        let known = english + russian
        guard known.contains(before),
              let source = installed().first(where: { source in
                  guard let identifier = id(source) else { return false }
                  return targets.contains(identifier)
              }),
              let after = id(source), TISSelectInputSource(source) == noErr,
              selectedID() == after else { return nil }
        return Change(before: before, after: after)
    }

    static func restore(_ change: Change) {
        guard selectedID() == change.after,
              let source = installed().first(where: { id($0) == change.before }) else { return }
        _ = TISSelectInputSource(source)
    }

    private static func installed() -> [TISInputSource] {
        TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] ?? []
    }

    private static func id(_ source: TISInputSource) -> String? {
        guard let pointer = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
        return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
    }
}
