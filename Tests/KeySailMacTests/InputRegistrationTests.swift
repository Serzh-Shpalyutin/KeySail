import AppKit
import Carbon
import KeySailCore
import Testing
@testable import KeySailMac

@MainActor
private final class RegistrationFixture: RegisteredShortcuts {
    let suite = "local.keysail.test.registration." + UUID().uuidString
    lazy var defaults = UserDefaults(suiteName: suite)!
    lazy var preferences = FeaturePreferences(defaults: defaults)
    let center = NotificationCenter()
    let editor = LocalEditor()
    var keys: InputRegistration.Bindings = [:]
    var actions: [(ShortcutAction) -> Void] = []
    var cleanups = 0
    var rejectInstall = false
    var conflict: HotKeys.Failure?
    var free = true

    lazy var registration = InputRegistration(defaults: defaults, center: center,
        canRegister: { [unowned self] _, _ in free },
        install: { [unowned self] bindings, handle in
            actions.append(handle)
            if rejectInstall { throw HotKeys.Failure.registration }
            keys = bindings
            return self
        })

    func replace(_ desired: InputRegistration.Bindings) throws {
        if let conflict { throw conflict }
        keys = desired
    }

    func set(_ action: ShortcutAction, chord: ShortcutChord?) throws {
        if let conflict { throw conflict }
        keys[action] = chord
    }

    func clean() {
        cleanups += 1
        keys = [:]
    }

    func controller(_ features: Set<AppFeature>) -> ManualCorrectionController {
        preferences.save(features)
        return ManualCorrectionController(editor: editor, model: nil, features: [], defaults: defaults,
                                          registration: registration)
    }

    func finish(_ controller: ManualCorrectionController) {
        controller.disable()
        defaults.removePersistentDomain(forName: suite)
    }

    func activate() {
        center.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }
}

@MainActor
struct InputRegistrationTests {
    @Test func captureUsesOnlyPhysicalCodeAndModifiers() throws {
        let code = UInt16(kVK_ANSI_S)
        let chord = try #require(ShortcutChord(keyCode: UInt32(code), modifiers: [.control, .option]))
        #expect(InputRegistration.decode(code: UInt16(kVK_Escape), flags: []) == .cancelled)
        #expect(InputRegistration.decode(code: code, flags: [.control]) == .invalid)
        #expect(InputRegistration.decode(code: code, flags: [.control, .option, .capsLock]) == .chord(chord))
    }

    @Test func registrationFailureIsSingleAttemptAndCanRecover() {
        let f = RegistrationFixture()
        let c = f.controller([.caseChange])
        defer { f.finish(c) }
        f.rejectInstall = true
        c.refreshPermission()
        #expect(!c.enabled && f.actions.count == 1 && f.keys.isEmpty)
        #expect(f.preferences.saved == [.manualLayout, .caseChange])
        f.rejectInstall = false
        c.refreshPermission()
        c.refreshPermission()
        #expect(c.enabled && c.caseEnabled && f.actions.count == 2)
        #expect(Set(f.keys.keys) == [.convert, .undo, .changeCase])
        f.actions[0](.undo)
        #expect(!c.message.contains("Нет недавнего"))
        f.actions[1](.undo)
        #expect(c.message.contains("Нет недавнего"))
    }

    @Test func shortcutCollisionRollbackAndRecordingInterruption() throws {
        let f = RegistrationFixture()
        let c = f.controller([.manualLayout])
        defer { f.finish(c) }
        c.refreshPermission()
        let original = f.keys
        let alternate = try #require(ShortcutChord(keyCode: UInt32(kVK_F9), modifiers: [.control, .option]))
        f.free = false
        #expect(c.setShortcut(.translate, chord: alternate) != nil)
        f.conflict = .registration
        #expect(c.setShortcut(.convert, chord: alternate) != nil)
        #expect(c.enabled && f.keys == original && c.shortcutBindings == ShortcutChord.defaults)
        f.conflict = nil
        #expect(c.setShortcut(.convert, chord: alternate) == nil)
        #expect(ShortcutStore(defaults: f.defaults).bindings[.convert] == alternate)
        #expect(c.beginShortcutRecording() && f.keys.isEmpty)
        #expect(!c.beginShortcutRecording() && c.resetShortcuts() != nil)
        f.activate()
        #expect(f.keys[.convert] == alternate)
        #expect(c.resetShortcuts() == nil && f.keys == original)
        #expect(c.beginShortcutRecording())
        f.conflict = .registration
        #expect(!c.endShortcutRecording())
        #expect(!c.enabled && f.cleanups == 1 && f.preferences.saved == [.manualLayout])
        f.conflict = nil
        c.refreshPermission()
        #expect(c.enabled && f.keys == original)
        f.conflict = .restoration
        #expect(c.setShortcut(.convert, chord: alternate) != nil)
        #expect(!c.enabled && f.cleanups == 2 && f.keys.isEmpty)
        #expect(ShortcutStore(defaults: f.defaults).bindings == ShortcutChord.defaults)
    }
}
