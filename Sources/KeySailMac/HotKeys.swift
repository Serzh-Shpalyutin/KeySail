import Carbon
import Foundation

/// Registers only deliberate OS-level chords, never reads typed characters.
@MainActor
final class HotKeys {
    typealias Action = ShortcutAction
    enum Failure: Error { case registration, restoration }
    private let handle: (Action) -> Void
    private var handler: EventHandlerRef?
    private var registrations: [Action: (ShortcutChord, EventHotKeyRef)] = [:]
    private static let signature: OSType = 0x4B534149 // KSAI

    init(bindings: [Action: ShortcutChord], handle: @escaping (Action) -> Void) throws {
        self.handle = handle
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let userData, let event else { return OSStatus(eventNotHandledErr) }
            var identifier = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &identifier)
            guard status == noErr, identifier.signature == 0x4B534149,
                  let action = Action(rawValue: identifier.id) else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<HotKeys>.fromOpaque(userData).takeUnretainedValue()
            MainActor.assumeIsolated {
                if owner.registrations[action] != nil { owner.handle(action) }
            }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { throw Failure.registration }
        do { try replace(bindings) } catch { clean(); throw error }
    }

    private static func register(_ chord: ShortcutChord, action: Action) throws -> EventHotKeyRef {
        var ref: EventHotKeyRef?
        let identifier = EventHotKeyID(signature: Self.signature, id: action.rawValue)
        let status = RegisterEventHotKey(chord.keyCode, chord.modifiers.rawValue, identifier,
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { throw Failure.registration }
        return ref
    }

    static func canRegister(_ chord: ShortcutChord, action: Action) -> Bool {
        guard let ref = try? register(chord, action: action) else { return false }
        UnregisterEventHotKey(ref)
        return true
    }

    private func unregister(_ action: Action) {
        if let previous = registrations.removeValue(forKey: action) { UnregisterEventHotKey(previous.1) }
    }

    func set(_ action: Action, chord: ShortcutChord?) throws {
        var desired = registrations.mapValues { $0.0 }
        desired[action] = chord
        try replace(desired)
    }

    /// Keep unchanged registrations; on conflict restore every previous chord.
    func replace(_ desired: [Action: ShortcutChord]) throws {
        let old = registrations.mapValues { $0.0 }
        let changed = Set(old.keys).union(desired.keys).filter { old[$0] != desired[$0] }
        for action in changed { unregister(action) }
        do {
            for action in changed.sorted(by: { $0.rawValue < $1.rawValue }) {
                if let chord = desired[action] { registrations[action] = (chord, try Self.register(chord, action: action)) }
            }
        } catch {
            for action in changed { unregister(action) }
            do {
                for action in changed.sorted(by: { $0.rawValue < $1.rawValue }) {
                    if let chord = old[action] { registrations[action] = (chord, try Self.register(chord, action: action)) }
                }
            } catch {
                throw Failure.restoration
            }
            throw Failure.registration
        }
    }

    func clean() {
        for action in Array(registrations.keys) { unregister(action) }
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }
    isolated deinit { clean() }
}
