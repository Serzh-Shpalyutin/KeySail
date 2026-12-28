import Carbon
import Foundation
import Testing
@testable import KeySailMac

@MainActor
struct ShortcutTests {
    @Test
    func validationAndPersistence() throws {
        let suite = "local.keysail.test.shortcuts." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortcutStore(defaults: defaults)
        #expect(store.bindings == ShortcutChord.defaults)
        #expect(ShortcutChord.validConfiguration(store.bindings))
        #expect(ShortcutChord(keyCode: UInt32(kVK_ANSI_C), modifiers: [.command]) == nil)
        #expect(ShortcutChord(keyCode: UInt32(kVK_ANSI_Z), modifiers: [.command, .shift]) == nil)
        #expect(ShortcutChord(keyCode: 65535, modifiers: [.control, .option]) == nil)
        let chord = try #require(ShortcutChord(keyCode: UInt32(kVK_ANSI_S), modifiers: [.command, .option]))
        #expect(chord.display == "⌥⌘S")
        var bindings = store.bindings
        bindings[.changeCase] = chord
        bindings[.toggleSpelling] = try #require(ShortcutChord(keyCode: UInt32(kVK_ANSI_P), modifiers: [.control, .option, .shift]))
        #expect(store.save(bindings))
        #expect(ShortcutStore(defaults: defaults).bindings == bindings)
        bindings[.convert] = chord
        #expect(!store.save(bindings))
        bindings[.convert] = nil
        #expect(!store.save(bindings))
        #expect(store.save(ShortcutChord.defaults))
        #expect(ShortcutStore(defaults: defaults).bindings == ShortcutChord.defaults)
    }

    @Test
    func registrationRollbackOnCollision() throws {
        // Use unusual test combinations without touching user mappings.
        let original = try #require(ShortcutChord(keyCode: UInt32(kVK_F11), modifiers: [.control, .option, .shift, .command]))
        let conflicting = try #require(ShortcutChord(keyCode: UInt32(kVK_F12), modifiers: [.control, .option, .shift, .command]))
        let first = try HotKeys(bindings: [.convert: original]) { _ in }
        defer { first.clean() }
        // Duplicate desired chords are refused by the OS. The old one must
        // still be registered after the failed transaction.
        #expect(throws: HotKeys.Failure.registration) {
            try first.replace([.convert: conflicting, .undo: conflicting])
        }
        #expect(!HotKeys.canRegister(original, action: .translate))
        #expect(HotKeys.canRegister(conflicting, action: .translate))
        try first.replace([.convert: conflicting])
        #expect(HotKeys.canRegister(original, action: .translate))
    }
}
