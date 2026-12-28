import AppKit
import Carbon

/// Optional, explicitly enabled passive event observer. It never reads
/// event.characters, stores key events, tracks typed words or alters events.
/// Emits bare Space down/up or a generic letter-release signal for opt-in early mode; other events invalidate pending work.
@MainActor
final class WordBoundaryMonitor {
    nonisolated static let ownEvent: Int64 = 0x4B535F45444954
    enum Boundary { case began, ended, letterBegan, letterEnded, pointerChanged, invalidated }
    private var token: Any?
    private nonisolated static let letterKeys: Set<UInt16> = [
        kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F,
        kVK_ANSI_G, kVK_ANSI_H, kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L,
        kVK_ANSI_M, kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R,
        kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U, kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X,
        kVK_ANSI_Y, kVK_ANSI_Z, kVK_ANSI_LeftBracket, kVK_ANSI_RightBracket,
        kVK_ANSI_Semicolon, kVK_ANSI_Quote, kVK_ANSI_Comma, kVK_ANSI_Period
    ].map { UInt16($0) }.reduce(into: Set<UInt16>()) { $0.insert($1) }

    static func classify(_ event: NSEvent) -> Boundary? {
        guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != Self.ownEvent else { return nil }
        let boundary: Boundary
        if (event.type == .keyDown || event.type == .keyUp),
           event.keyCode == UInt16(kVK_Space),
           event.modifierFlags.intersection([.command, .control, .option, .shift, .function]).isEmpty {
            // AppKit's isARepeat is only valid for keyDown events.
            boundary = event.type == .keyDown
                ? (event.isARepeat ? .invalidated : .began)
                : .ended
        } else if (event.type == .keyDown || event.type == .keyUp),
                  event.modifierFlags.intersection([.command, .control, .option, .function]).isEmpty,
                  Self.letterKeys.contains(event.keyCode) {
            boundary = event.type == .keyDown ? .letterBegan : .letterEnded
        } else if event.type == .leftMouseDown || event.type == .rightMouseDown || event.type == .otherMouseDown {
            boundary = .pointerChanged
        } else {
            boundary = .invalidated
        }
        return boundary
    }

    init?(onBoundary: @escaping @MainActor (Boundary) -> Void) {
        let mask: NSEvent.EventTypeMask = [.keyDown, .keyUp, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        token = NSEvent.addGlobalMonitorForEvents(matching: mask) { event in
            guard let boundary = Self.classify(event) else { return }
            MainActor.assumeIsolated { onBoundary(boundary) }
        }
        guard token != nil else { return nil }
    }

    func stop() {
        if let token { NSEvent.removeMonitor(token); self.token = nil }
    }

    isolated deinit { stop() }
}

/// Only one outstanding liveness check. No events, timestamps, text or
/// per-app history. A missed notification must never replay a correction.
struct BoundaryHealth {
    private(set) var waiting = false
    mutating func witness() -> Bool {
        guard !waiting else { return false }
        waiting = true
        return true
    }
    mutating func observed() { waiting = false }
    mutating func expired(stillEligible: Bool) -> Bool {
        defer { waiting = false }
        return waiting && stillEligible
    }
}
