import AppKit
import Carbon
import CoreGraphics
import KeySailCore

/// Capitalizes the user's first physical letter *before* it enters a rich
/// editor. No selection, replacement, clipboard, key history or new events.
/// Only checks a possible beginning after focus/navigation changes.
@MainActor
final class FirstLetterTap {
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    struct Gate {
        private var armed = true
        private var pid: pid_t?
        mutating func reset() { armed = true; pid = nil }
        mutating func take(_ code: UInt16, pid: pid_t, flags: CGEventFlags, repeating: Bool) -> Bool {
            if self.pid != pid { armed = true; self.pid = pid }
            if !flags.intersection([.maskCommand, .maskControl, .maskAlternate]).isEmpty ||
                FirstLetterTap.navigationKeys.contains(code) {
                armed = true
                return false
            }
            guard !repeating, armed, FirstLetterTap.physicalKeys[code] != nil else { return false }
            armed = false
            return flags.intersection([.maskShift, .maskAlphaShift, .maskSecondaryFn, .maskNumericPad]).isEmpty
        }
    }
    private var gate = Gate()
    let witnessOnly: Bool
    private let initial: (pid_t, String, UInt16) -> UInt16?
    private let spaceWitness: () -> Void
    private let onRecovery: (Bool) -> Void

    init?(witnessOnly: Bool = false, initial: @escaping (pid_t, String, UInt16) -> UInt16?,
          spaceWitness: @escaping () -> Void, onRecovery: @escaping (Bool) -> Void) {
        self.witnessOnly = witnessOnly
        self.initial = initial
        self.spaceWitness = spaceWitness
        self.onRecovery = onRecovery
        let mask: CGEventMask = 1 << CGEventType.keyDown.rawValue
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                        options: witnessOnly ? .listenOnly : .defaultTap, eventsOfInterest: mask,
                                        callback: { _, type, event, userInfo in
            guard let userInfo, event.getIntegerValueField(.eventSourceUserData) != WordBoundaryMonitor.ownEvent else { return Unmanaged.passUnretained(event) }
            let owner = Unmanaged<FirstLetterTap>.fromOpaque(userInfo).takeUnretainedValue()
            let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
            let flags = event.flags
            let repeating = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            let uppercase: UInt16? = MainActor.assumeIsolated {
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    owner.reset()
                    if let port = owner.port { CGEvent.tapEnable(tap: port, enable: true) }
                    owner.onRecovery(owner.active)
                    return nil
                }
                guard type == .keyDown else { return nil }
                return owner.capitalLetter(code: code, flags: flags, repeating: repeating)
            }
            if let uppercase { FirstLetterTap.capitalize(event, with: uppercase) }
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return nil }
        port = tap
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    /// Only the current event is modified. No additional keyDown/keyUp.
    nonisolated static func capitalize(_ event: CGEvent, with letter: UInt16) {
        var uppercase = letter
        event.flags.insert(.maskShift)
        event.keyboardSetUnicodeString(stringLength: 1, unicodeString: &uppercase)
    }

    var active: Bool { port.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    func reset() { gate.reset() }

    func stop() {
        if let port { CGEvent.tapEnable(tap: port, enable: false); CFMachPortInvalidate(port) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        source = nil
        port = nil
    }

    static func isSpace(_ code: UInt16, flags: CGEventFlags, repeating: Bool) -> Bool {
        code == UInt16(kVK_Space) && !repeating &&
            flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskSecondaryFn]).isEmpty
    }

    private func capitalLetter(code: UInt16, flags: CGEventFlags, repeating: Bool) -> UInt16? {
        if witnessOnly {
            // In passive mode no key is resolved to a letter, no AX field
            // is queried and the event cannot be changed.
            if Self.isSpace(code, flags: flags, repeating: repeating), !IsSecureEventInputEnabled() {
                spaceWitness()
            }
            return nil
        }
        guard !IsSecureEventInputEnabled(), let app = NSWorkspace.shared.frontmostApplication,
              let bundle = app.bundleIdentifier?.lowercased() else { reset(); return nil }
        // Check passive delivery in native editors too. The witness only
        // arms a watchdog, never a correction or a second Space event.
        if Self.isSpace(code, flags: flags, repeating: repeating) {
            spaceWitness()
        }
        guard bundle == "com.openai.codex" || EditorAccess.nativeBrowser(bundle) else { reset(); return nil }
        guard gate.take(code, pid: app.processIdentifier, flags: flags, repeating: repeating) else { return nil }
        return initial(app.processIdentifier, bundle, code)
    }

    nonisolated private static let navigationKeys = Set([
        kVK_Return, kVK_ANSI_KeypadEnter, kVK_Delete, kVK_ForwardDelete, kVK_Tab,
        kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow, kVK_Home, kVK_End, kVK_Escape
    ].map { UInt16($0) })

    nonisolated private static let physicalKeys: [UInt16: String] = Dictionary(uniqueKeysWithValues: [
        (kVK_ANSI_A,"a"),(kVK_ANSI_B,"b"),(kVK_ANSI_C,"c"),(kVK_ANSI_D,"d"),(kVK_ANSI_E,"e"),
        (kVK_ANSI_F,"f"),(kVK_ANSI_G,"g"),(kVK_ANSI_H,"h"),(kVK_ANSI_I,"i"),(kVK_ANSI_J,"j"),
        (kVK_ANSI_K,"k"),(kVK_ANSI_L,"l"),(kVK_ANSI_M,"m"),(kVK_ANSI_N,"n"),(kVK_ANSI_O,"o"),
        (kVK_ANSI_P,"p"),(kVK_ANSI_Q,"q"),(kVK_ANSI_R,"r"),(kVK_ANSI_S,"s"),(kVK_ANSI_T,"t"),
        (kVK_ANSI_U,"u"),(kVK_ANSI_V,"v"),(kVK_ANSI_W,"w"),(kVK_ANSI_X,"x"),(kVK_ANSI_Y,"y"),
        (kVK_ANSI_Z,"z"),(kVK_ANSI_LeftBracket,"["),(kVK_ANSI_RightBracket,"]"),
        (kVK_ANSI_Semicolon,";"),(kVK_ANSI_Quote,"'"),(kVK_ANSI_Comma,","),(kVK_ANSI_Period,".")
    ].map { (UInt16($0.0), $0.1) })

    static func reserved(_ uppercase: UInt16, source: InputLanguage,
                         words: Set<String>, entries: [UserDictionaryEntry]) -> Bool {
        guard let scalar = UnicodeScalar(uppercase) else { return true }
        let letter = String(scalar).lowercased()
        let other = LayoutConverter().convert(letter, from: source)
        func matches(_ word: String) -> Bool {
            word.hasPrefix(letter) || (other.map { word.hasPrefix($0) } ?? false)
        }
        return words.contains(where: matches) || entries.contains { matches($0.normalized) }
    }

    static func uppercase(code: UInt16, source: InputLanguage) -> UInt16? {
        guard let latin = physicalKeys[code] else { return nil }
        let letter = source == .english ? latin : LayoutConverter().convert(latin, from: .english)
        guard let letter, letter.count == 1, letter.allSatisfy(\.isLetter),
              letter.uppercased().utf16.count == 1 else { return nil }
        return letter.uppercased().utf16.first
    }

    isolated deinit { stop() }
}
