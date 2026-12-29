import AppKit
import Carbon
import Foundation

public enum ShortcutAction: UInt32, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case convert = 1, undo, translate, changeCase, toggleLayout, toggleEarly, toggleSpelling, toggleCapitalization, toggleSubstitution, captureScreenshot
    public var id: UInt32 { rawValue }
    public var required: Bool { rawValue <= 4 }
    public var title: String {
        switch self {
        case .convert: "Исправить раскладку"
        case .undo: "Отменить последнее исправление"
        case .translate: "Перевод выделенного текста"
        case .changeCase: "Смена регистра"
        case .toggleLayout: "Вкл/выкл автосмену раскладки"
        case .toggleEarly: "Вкл/выкл раннее исправление"
        case .toggleSpelling: "Вкл/выкл исправление опечаток"
        case .toggleCapitalization: "Вкл/выкл капитализацию"
        case .toggleSubstitution: "Вкл/выкл автоподмену"
        case .captureScreenshot: "Сделать скриншот"
        }
    }
}

public struct ShortcutModifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let control = Self(rawValue: UInt32(controlKey))
    public static let option = Self(rawValue: UInt32(optionKey))
    public static let shift = Self(rawValue: UInt32(shiftKey))
    public static let command = Self(rawValue: UInt32(cmdKey))
    public static let ordered: [(Self, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
    public static let valid: Self = [.control, .option, .shift, .command]
}

public struct ShortcutKey: Identifiable, Hashable, Sendable {
    public let code: UInt32
    public let title: String
    public var id: UInt32 { code }
    public static let choices: [Self] = {
        let letters: [(Int, String)] = [
            (kVK_ANSI_A,"A"),(kVK_ANSI_B,"B"),(kVK_ANSI_C,"C"),(kVK_ANSI_D,"D"),(kVK_ANSI_E,"E"),(kVK_ANSI_F,"F"),
            (kVK_ANSI_G,"G"),(kVK_ANSI_H,"H"),(kVK_ANSI_I,"I"),(kVK_ANSI_J,"J"),(kVK_ANSI_K,"K"),(kVK_ANSI_L,"L"),
            (kVK_ANSI_M,"M"),(kVK_ANSI_N,"N"),(kVK_ANSI_O,"O"),(kVK_ANSI_P,"P"),(kVK_ANSI_Q,"Q"),(kVK_ANSI_R,"R"),
            (kVK_ANSI_S,"S"),(kVK_ANSI_T,"T"),(kVK_ANSI_U,"U"),(kVK_ANSI_V,"V"),(kVK_ANSI_W,"W"),(kVK_ANSI_X,"X"),
            (kVK_ANSI_Y,"Y"),(kVK_ANSI_Z,"Z"),
            (kVK_ANSI_0,"0"),(kVK_ANSI_1,"1"),(kVK_ANSI_2,"2"),(kVK_ANSI_3,"3"),(kVK_ANSI_4,"4"),
            (kVK_ANSI_5,"5"),(kVK_ANSI_6,"6"),(kVK_ANSI_7,"7"),(kVK_ANSI_8,"8"),(kVK_ANSI_9,"9"),
            (kVK_ANSI_Minus,"-"),(kVK_ANSI_Equal,"="),(kVK_ANSI_LeftBracket,"["),(kVK_ANSI_RightBracket,"]"),
            (kVK_ANSI_Semicolon,";"),(kVK_ANSI_Quote,"'"),(kVK_ANSI_Comma,","),(kVK_ANSI_Period,"."),
            (kVK_ANSI_Slash,"/"),(kVK_ANSI_Backslash,"\\"),(kVK_ANSI_Grave,"`"),(kVK_Space,"Пробел"),
            (kVK_F1,"F1"),(kVK_F2,"F2"),(kVK_F3,"F3"),(kVK_F4,"F4"),(kVK_F5,"F5"),(kVK_F6,"F6"),
            (kVK_F7,"F7"),(kVK_F8,"F8"),(kVK_F9,"F9"),(kVK_F10,"F10"),(kVK_F11,"F11"),(kVK_F12,"F12")
        ]
        return letters.map { Self(code: UInt32($0.0), title: $0.1) }
    }()
}

public struct ShortcutChord: Codable, Hashable, Sendable {
    public let keyCode: UInt32
    public let modifiers: ShortcutModifiers

    public init?(keyCode: UInt32, modifiers: ShortcutModifiers) {
        guard ShortcutKey.choices.contains(where: { $0.code == keyCode }),
              modifiers.rawValue & ~ShortcutModifiers.valid.rawValue == 0,
              ShortcutModifiers.ordered.filter({ modifiers.contains($0.0) }).count >= 2 else { return nil }
        // Avoid common built-in editing/navigation shortcuts that would be
        // especially surprising even with Shift+Command.
        if modifiers == [.command, .shift],
           [kVK_ANSI_Z, kVK_ANSI_S, kVK_ANSI_N, kVK_ANSI_T, kVK_ANSI_W, kVK_ANSI_Q,
            kVK_ANSI_A, kVK_ANSI_C, kVK_ANSI_V].map(UInt32.init).contains(keyCode) { return nil }
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
    public var keys: [String] {
        ShortcutModifiers.ordered.filter { modifiers.contains($0.0) }.map(\.1)
            + [ShortcutKey.choices.first { $0.code == keyCode }?.title ?? "?"]
    }
    public var display: String { keys.joined() }

    /// AppKit draws the accelerator in its native right-aligned menu column.
    public var menuKeyEquivalent: String {
        guard let title = ShortcutKey.choices.first(where: { $0.code == keyCode })?.title else { return "" }
        if title == "Пробел" { return " " }
        if title.hasPrefix("F"), let number = Int(title.dropFirst()), (1...12).contains(number),
           let scalar = UnicodeScalar(Int(NSF1FunctionKey) + number - 1) {
            return String(scalar)
        }
        return title.lowercased()
    }

    public var menuModifierMask: NSEvent.ModifierFlags {
        var mask: NSEvent.ModifierFlags = []
        if modifiers.contains(.control) { mask.insert(.control) }
        if modifiers.contains(.option) { mask.insert(.option) }
        if modifiers.contains(.shift) { mask.insert(.shift) }
        if modifiers.contains(.command) { mask.insert(.command) }
        return mask
    }
    public static let screenshotDefault = Self(keyCode: UInt32(kVK_ANSI_S), modifiers: [.control, .option])!
    public static let defaults: [ShortcutAction: Self] = [
        .convert: Self(keyCode: UInt32(kVK_ANSI_K), modifiers: [.control, .option])!,
        .undo: Self(keyCode: UInt32(kVK_ANSI_Z), modifiers: [.control, .option])!,
        .translate: Self(keyCode: UInt32(kVK_ANSI_T), modifiers: [.control, .option])!,
        .changeCase: Self(keyCode: UInt32(kVK_ANSI_C), modifiers: [.control, .option])!,
        .captureScreenshot: screenshotDefault
    ]

    public static func validConfiguration(_ bindings: [ShortcutAction: Self]) -> Bool {
        ShortcutAction.allCases.filter(\.required).allSatisfy { bindings[$0] != nil }
            && Set(bindings.values).count == bindings.count
            && bindings.values.allSatisfy { Self(keyCode: $0.keyCode, modifiers: $0.modifiers) != nil }
    }
}

@MainActor
final class ShortcutStore {
    private let defaults: UserDefaults
    private let key = "keysail.shortcuts.v1"
    private let screenshotMigration = "keysail.shortcuts.captureDefault.v1"
    private(set) var bindings: [ShortcutAction: ShortcutChord]
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode([ShortcutAction: ShortcutChord].self, from: data),
           ShortcutChord.validConfiguration(saved) { bindings = saved }
        else { bindings = ShortcutChord.defaults }
        // Existing 0.9.2/0.9.3 installs may have no screenshot shortcut.
        // Never replace a custom binding or steal a chord assigned to another action.
        if !defaults.bool(forKey: screenshotMigration) {
            var next = bindings
            if next[.captureScreenshot] == nil, !next.values.contains(ShortcutChord.screenshotDefault) {
                next[.captureScreenshot] = ShortcutChord.screenshotDefault
            }
            if save(next) { defaults.set(true, forKey: screenshotMigration) }
        }
    }
    func save(_ value: [ShortcutAction: ShortcutChord]) -> Bool {
        guard ShortcutChord.validConfiguration(value), let data = try? JSONEncoder().encode(value) else { return false }
        defaults.set(data, forKey: key)
        bindings = value
        return true
    }
}
