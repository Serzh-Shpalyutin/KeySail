import AppKit
import Carbon
import KeySailCore

@MainActor
protocol RegisteredShortcuts: AnyObject {
    func replace(_ desired: [ShortcutAction: ShortcutChord]) throws
    func set(_ action: ShortcutAction, chord: ShortcutChord?) throws
    func clean()
}

extension HotKeys: RegisteredShortcuts {}

public enum ShortcutCapture: Equatable {
    case cancelled, invalid
    case chord(ShortcutChord)
}

/// A Carbon registration and its foreground observer have the same lifetime.
/// Settings capture is local to KeySail and never reads event.characters.
@MainActor
final class InputRegistration {
    typealias Bindings = [ShortcutAction: ShortcutChord]
    typealias Install = (Bindings, @escaping (ShortcutAction) -> Void) throws -> any RegisteredShortcuts
    private let install: Install
    private let canRegister: (ShortcutChord, ShortcutAction) -> Bool
    private let center: NotificationCenter
    private let shortcutStore: ShortcutStore
    private var hotKeys: (any RegisteredShortcuts)?
    private var activation: NSObjectProtocol?
    private var capture: Any?
    private var generation = 0
    private(set) var recording = false
    private(set) var screenshotRegistered = false
    var active: Bool { hotKeys != nil }
    var bindings: Bindings { shortcutStore.bindings }

    init(
        defaults: UserDefaults, center: NotificationCenter = NSWorkspace.shared.notificationCenter,
        canRegister: @escaping (ShortcutChord, ShortcutAction) -> Bool = { HotKeys.canRegister($0, action: $1) },
        install: @escaping Install = { try HotKeys(bindings: $0, handle: $1) }
    ) {
        shortcutStore = ShortcutStore(defaults: defaults)
        self.center = center
        self.install = install
        self.canRegister = canRegister
    }

    func start(
        features: Set<AppFeature>, handle: @escaping (ShortcutAction) -> Void,
        activated: @escaping @MainActor () -> Void
    ) throws {
        guard !active, !recording else { throw HotKeys.Failure.registration }
        generation &+= 1
        let current = generation
        // The new optional capture chord must never prevent older input
        // functions from starting, even if a different app owns that chord.
        var desired = activeShortcuts(bindings, features: features)
        let screenshot = desired.removeValue(forKey: .captureScreenshot)
        hotKeys = try install(desired) { [weak self] action in
            guard let self, self.generation == current, self.active, !self.recording else { return }
            guard action != .captureScreenshot || self.screenshotRegistered else { return }
            handle(action)
        }
        registerScreenshotIfAvailable(screenshot)
        activation = center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard self?.generation == current else { return }
                activated()
            }
        }
    }

    private func registerScreenshotIfAvailable(_ chord: ShortcutChord?) {
        screenshotRegistered = false
        guard let chord, let hotKeys else { return }
        do {
            try hotKeys.set(.captureScreenshot, chord: chord)
            screenshotRegistered = true
        } catch { /* Existing registrations remain intact; configured chord is retained. */ }
    }

    func stop() {
        generation &+= 1
        stopCapture()
        if let activation { center.removeObserver(activation) }
        activation = nil
        hotKeys?.clean()
        hotKeys = nil
        screenshotRegistered = false
    }

    isolated deinit { stop() }

    func set(_ action: ShortcutAction, enabled: Bool) throws {
        guard active, !recording else { throw HotKeys.Failure.registration }
        try hotKeys?.set(action, chord: enabled ? bindings[action] : nil)
    }

    func beginRecording() -> Bool {
        guard !recording else { return false }
        do { try hotKeys?.replace([:]) } catch { return false }
        screenshotRegistered = false
        recording = true
        return true
    }

    static func decode(code: UInt16, flags: NSEvent.ModifierFlags) -> ShortcutCapture {
        if code == UInt16(kVK_Escape) { return .cancelled }
        var modifiers: ShortcutModifiers = []
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }
        guard let chord = ShortcutChord(keyCode: UInt32(code), modifiers: modifiers) else { return .invalid }
        return .chord(chord)
    }

    func captureLocal(_ result: @escaping (ShortcutCapture) -> Void) -> Bool {
        guard recording, capture == nil else { return false }
        capture = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let code = event.keyCode
            let flags = event.modifierFlags
            let repeating = event.isARepeat
            let consumed = MainActor.assumeIsolated {
                guard self?.recording == true else { return false }
                if !repeating { result(Self.decode(code: code, flags: flags)) }
                return true
            }
            return consumed ? nil : event
        }
        return capture != nil
    }

    private func stopCapture() {
        recording = false
        if let capture { NSEvent.removeMonitor(capture) }
        capture = nil
    }

    func endRecording(features: Set<AppFeature>) -> Bool {
        guard recording else { return true }
        stopCapture()
        do {
            var desired = activeShortcuts(bindings, features: features)
            let screenshot = desired.removeValue(forKey: .captureScreenshot)
            try hotKeys?.replace(desired)
            registerScreenshotIfAvailable(screenshot)
            return true
        } catch {
            stop()
            return false
        }
    }

    private func activeShortcuts(_ bindings: Bindings, features: Set<AppFeature>) -> Bindings {
        bindings.filter { action, _ in
            switch action {
            case .convert, .undo: true
            case .translate: features.contains(.translation)
            case .changeCase: features.contains(.caseChange)
            default: true
            }
        }
    }

    func setShortcut(_ action: ShortcutAction, chord: ShortcutChord?, features: Set<AppFeature>) -> String? {
        var next = bindings
        next[action] = chord
        guard ShortcutChord.validConfiguration(next) else {
            if let chord, let occupied = bindings.first(where: { $0.key != action && $0.value == chord }) {
                return "Сочетание уже назначено: \(occupied.key.title)."
            }
            return "Нужно уникальное сочетание минимум с двумя модификаторами."
        }
        if let chord, bindings[action] != chord,
            !active || activeShortcuts(next, features: features)[action] == nil,
            !canRegister(chord, action)
        {
            return "Сочетание занято системой или другим приложением."
        }
        return installShortcuts(next, features: features, retryScreenshot: action == .captureScreenshot)
    }

    func installShortcuts(_ next: Bindings, features: Set<AppFeature>, retryScreenshot: Bool = true) -> String? {
        guard !recording, ShortcutChord.validConfiguration(next) else { return "Заверши запись сочетания." }
        var desired = activeShortcuts(next, features: features)
        if !retryScreenshot, !screenshotRegistered { desired.removeValue(forKey: .captureScreenshot) }
        var previous = activeShortcuts(bindings, features: features)
        if !screenshotRegistered { previous.removeValue(forKey: .captureScreenshot) }
        do {
            try hotKeys?.replace(desired)
        } catch HotKeys.Failure.restoration {
            stop()
            return "Не удалось восстановить клавиши. Режимы приостановлены; включи их заново."
        } catch { return "Сочетание занято системой или другим приложением. Прежние клавиши сохранены." }
        guard shortcutStore.save(next) else {
            do { try hotKeys?.replace(previous) } catch { stop() }
            return "Не удалось сохранить сочетания."
        }
        screenshotRegistered = active && desired[.captureScreenshot] != nil
        return nil
    }
}
