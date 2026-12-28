import Testing
@testable import KeySailMac

@MainActor
struct CodexFocusRecoveryTests {
    @Test func onlyExplicitFocusInTheActiveProcessIsAccepted() {
        struct Node { let pid: Int; let focused: Bool }
        let correct = Node(pid: 42, focused: true)
        let other = Node(pid: 19, focused: true)
        let stale = Node(pid: 42, focused: false)
        let window = Node(pid: 42, focused: false)
        func choose(_ system: Node?, _ win: Node?, _ field: Node?, active: Bool = true) -> Node? {
            CodexFocusRecovery.choose(active: { active }, system: { system }, focusedWindow: { win },
                focusedIn: { _ in field }, owns: { $0.pid == 42 }, isFocused: { $0.focused })
        }
        #expect(choose(correct, nil, nil)?.pid == 42)
        #expect(choose(nil, window, correct)?.pid == 42)
        #expect(choose(other, window, correct)?.pid == 42)
        #expect(choose(nil, window, other) == nil)
        #expect(choose(nil, other, correct) == nil)
        #expect(choose(nil, window, stale) == nil)
        #expect(choose(correct, window, correct, active: false) == nil)
        #expect(choose(nil, nil, correct) == nil)
    }

    @Test func activationIsNeverRepeatedOnEveryKey() {
        var gate = CodexFocusRecovery.ActivationGate()
        let first = gate.take(42)
        let repeatFirst = gate.take(42)
        let second = gate.take(43)
        let repeatSecond = gate.take(43)
        #expect(first && !repeatFirst && second && !repeatSecond)
    }
}
