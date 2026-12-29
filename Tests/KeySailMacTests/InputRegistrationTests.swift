import AppKit
import Carbon
import KeySailCore
import Testing

@testable import KeySailMac

@MainActor
private final class FixtureTap: InputTap {
    let witnessOnly: Bool
    var active = true
    let witness: () -> Void
    init(_ passive: Bool, _ witness: @escaping () -> Void) {
        witnessOnly = passive
        self.witness = witness
    }
    func reset() {}
    func stop() { active = false }
}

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
    var rejectScreenshot = false
    var conflict: HotKeys.Failure?
    var free = true
    var listen = true
    var rejectMonitor = false
    var subscriptions: [InputMonitor.Receive] = []
    var removed = 0
    var taps: [FixtureTap] = []
    var interval = Duration.seconds(30)
    lazy var input = InputMonitor(
        subscribe: { [unowned self] receive in
            subscriptions.append(receive)
            guard !rejectMonitor else { return nil }
            return { [weak self] in self?.removed += 1 }
        },
        makeTap: { [unowned self] passive, _, witness, _ in
            let tap = FixtureTap(passive, witness)
            taps.append(tap)
            return tap
        })

    lazy var registration = InputRegistration(
        defaults: defaults, center: center,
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
        if action == .captureScreenshot, rejectScreenshot { throw HotKeys.Failure.registration }
        if let conflict { throw conflict }
        keys[action] = chord
    }

    func clean() {
        cleanups += 1
        keys = [:]
    }

    func controller(_ features: Set<AppFeature>) -> ManualCorrectionController {
        preferences.save(features)
        return ManualCorrectionController(
            editor: editor, model: nil, features: [], defaults: defaults,
            registration: registration, input: input,
            permissions: PermissionMonitor(interval: interval, listen: { [unowned self] in listen }))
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
        #expect(Set(f.keys.keys) == [.convert, .undo, .changeCase, .captureScreenshot])
        f.actions[0](.undo)
        #expect(!c.message.contains("Нет недавнего"))
        f.actions[1](.undo)
        #expect(c.message.contains("Нет недавнего"))
    }

    @Test func screenshotConflictDoesNotDisableLayoutShortcuts() {
        let f = RegistrationFixture()
        f.rejectScreenshot = true
        let c = f.controller([.manualLayout, .layout])
        defer { f.finish(c) }
        c.refreshPermission()
        #expect(c.enabled && c.automaticEnabled)
        #expect(!c.screenshotShortcutActive)
        #expect(f.keys[.convert] != nil && f.keys[.undo] != nil)
        #expect(f.keys[.captureScreenshot] == nil)
        #expect(c.shortcutBindings[.captureScreenshot] == ShortcutChord.screenshotDefault)
        f.rejectScreenshot = false
        #expect(c.beginShortcutRecording())
        #expect(c.endShortcutRecording())
        #expect(c.screenshotShortcutActive)
        #expect(f.keys[.captureScreenshot] == ShortcutChord.screenshotDefault)
        var invoked = 0
        c.onScreenshotRequested = { invoked += 1 }
        f.actions.last?(.captureScreenshot)
        #expect(invoked == 1)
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
    @Test func revocationInvalidatesQueuedInputAndRestoresOnlyChosenFeatures() async throws {
        let f = RegistrationFixture()
        let chosen: Set<AppFeature> = [.manualLayout, .capitalization, .caseChange]
        let c = f.controller(chosen)
        defer { f.finish(c) }
        c.refreshPermission()
        let old = try #require(f.subscriptions.first)
        let tap = try #require(f.taps.last)
        #expect(!tap.witnessOnly && c.firstLetterInputReady)
        f.editor.open("привет", native: true)
        old(.began)
        old(.ended)
        f.editor.append(" ")
        f.editor.trusted = false
        c.refreshPermission()
        #expect(!c.trusted && !c.enabled && !c.caseEnabled && !c.firstLetterInputReady)
        #expect(f.keys.isEmpty && f.removed == 1 && !tap.active)
        #expect(c.featureSelected(.capitalization) && f.preferences.saved == chosen)
        let reads = f.editor.reads
        f.activate()
        old(.began)
        old(.ended)
        f.editor.trusted = true
        c.refreshPermission()
        c.refreshPermission()
        old(.began)
        old(.ended)
        try await Task.sleep(for: .milliseconds(150))
        #expect(f.editor.revokedAccesses == 0 && f.editor.reads == reads && f.editor.writes == 0)
        #expect(c.capitalizationEnabled && c.caseEnabled && !c.spellingEnabled && !c.automaticEnabled)
        #expect(!c.translationEnabled && !c.earlyEnabled && f.actions.count == 2 && f.subscriptions.count == 2)
        let new = try #require(f.subscriptions.last)
        new(.began)
        new(.ended)
        #expect(f.editor.view.string == "Привет " && f.editor.writes == 1 && c.confirmedEdits == 1)
        #expect(f.editor.view.selectedRange() == NSRange(location: 7, length: 0))
    }

    @Test func optionalAccessChangeRebindsOnlyInputAndCancelsOldProbe() async throws {
        let f = RegistrationFixture()
        let c = f.controller([.layout])
        defer { f.finish(c) }
        c.refreshPermission()
        let old = try #require(f.subscriptions.first)
        let passive = try #require(f.taps.last)
        #expect(passive.active && passive.witnessOnly)
        passive.witness()
        f.listen = false
        c.refreshPermission()
        #expect(!passive.active && f.taps.count == 1 && f.removed == 1)
        #expect(f.actions.count == 1 && f.cleanups == 0 && c.enabled && c.automaticEnabled)
        f.listen = true
        c.refreshPermission()
        c.refreshPermission()
        old(.began)
        passive.witness()
        try await Task.sleep(for: .milliseconds(420))
        #expect(f.taps.count == 2 && f.taps.last?.active == true)
        #expect(f.subscriptions.count == 3 && f.removed == 2 && c.boundariesReceived == 0)
        #expect(f.editor.reads == 0 && f.editor.writes == 0)
        f.taps.last?.witness()
        f.rejectMonitor = true
        try await Task.sleep(for: .milliseconds(420))
        #expect(f.subscriptions.count == 4 && f.removed == 2 && f.input.connected)
        f.editor.open("тест ", native: true)
        f.subscriptions.last?(.began)
        #expect(c.boundariesReceived == 0)
        let previous = try #require(f.subscriptions.dropLast().last)
        previous(.began)
        #expect(c.boundariesReceived == 1 && c.automaticEnabled && f.preferences.saved == [.manualLayout, .layout])
    }

    @Test func failedObserverKeepsManualShortcutsAndRecoversOnRefresh() {
        let f = RegistrationFixture()
        let c = f.controller([.layout, .capitalization, .caseChange])
        defer { f.finish(c) }
        f.rejectMonitor = true
        c.refreshPermission()
        #expect(f.subscriptions.count == 1 && !c.automaticEnabled && !c.capitalizationEnabled)
        #expect(c.enabled && c.caseEnabled && f.actions.count == 1)
        #expect(f.preferences.saved == [.manualLayout, .layout, .capitalization, .caseChange])
        f.rejectMonitor = false
        c.refreshPermission()
        #expect(c.automaticEnabled && c.capitalizationEnabled && f.subscriptions.count == 2 && f.actions.count == 1)
        c.setEnabled(false)
        f.editor.trusted = false
        c.refreshPermission()
        f.editor.trusted = true
        c.refreshPermission()
        #expect(!c.enabled && f.preferences.saved == [] && f.actions.count == 1)
    }

    @Test func pauseExtensionRevocationAndActivationCannotReviveOldHandlers() async throws {
        let f = RegistrationFixture()
        let c = f.controller([.layout, .caseChange])
        defer { f.finish(c) }
        c.refreshPermission()
        #expect(c.beginShortcutRecording())
        c.pauseFunctions(until: Date().addingTimeInterval(0.05))
        c.pauseFunctions(for: .thirtyMinutes)
        f.activate()
        f.editor.trusted = false
        c.refreshPermission()
        try await Task.sleep(for: .milliseconds(110))
        #expect(c.isPaused && f.keys.isEmpty && !f.registration.recording)
        c.resumeFunctions()
        #expect(!c.isPaused && !c.enabled && f.actions.count == 1)
        f.editor.trusted = true
        c.refreshPermission()
        #expect(c.automaticEnabled && c.caseEnabled && f.actions.count == 2 && f.subscriptions.count == 2)
        f.taps.last?.witness()
        f.activate()
        try await Task.sleep(for: .milliseconds(420))
        #expect(f.subscriptions.count == 2 && f.editor.reads == 0)
        #expect(c.beginShortcutRecording())
        f.editor.trusted = false
        #expect(!c.endShortcutRecording())
        #expect(
            !f.registration.active && f.keys.isEmpty && f.preferences.saved == [.manualLayout, .layout, .caseChange])
    }

    @Test func permissionWatchRecoversWithoutMenuAndStopsOnShutdown() async throws {
        let f = RegistrationFixture()
        f.interval = .milliseconds(10)
        let c = f.controller([.layout])
        defer { f.finish(c) }
        c.refreshPermission()
        f.editor.trusted = false
        try await Task.sleep(for: .milliseconds(90))
        #expect(!c.trusted && !c.enabled && f.cleanups == 1 && f.keys.isEmpty)
        f.editor.trusted = true
        try await Task.sleep(for: .milliseconds(90))
        #expect(c.trusted && c.automaticEnabled && f.actions.count == 2 && f.subscriptions.count == 2)
        f.listen = false
        try await Task.sleep(for: .milliseconds(90))
        #expect(f.subscriptions.count == 3 && f.actions.count == 2 && f.taps.last?.active == false)
        c.disable()
        f.listen = true
        try await Task.sleep(for: .milliseconds(90))
        #expect(!c.enabled && f.actions.count == 2 && f.subscriptions.count == 3)
        #expect(f.editor.reads == 0 && f.editor.writes == 0)
    }

    @Test func diagnosticsReconnectRecoversFailedObserverAndCoalescesAccessChange() async throws {
        let f = RegistrationFixture()
        let c = f.controller([.layout])
        defer { f.finish(c) }
        f.rejectMonitor = true
        c.refreshPermission()
        #expect(!c.automaticEnabled && f.subscriptions.count == 1)
        f.rejectMonitor = false
        c.reconnectInput()
        #expect(c.automaticEnabled && f.subscriptions.count == 2)
        f.taps.last?.witness()
        #expect(c.beginShortcutRecording())
        #expect(c.endShortcutRecording())
        try await Task.sleep(for: .milliseconds(420))
        #expect(f.subscriptions.count == 2)
        f.listen = false
        c.reconnectInput()
        #expect(f.subscriptions.count == 3 && f.removed == 1 && f.actions.count == 1)
        c.setEnabled(false)
        c.reconnectInput()
        #expect(!c.enabled && f.subscriptions.count == 3)
    }
}
