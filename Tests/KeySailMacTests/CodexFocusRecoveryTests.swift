import Foundation
import Testing
@testable import KeySailMac

@MainActor
struct CodexFocusRecoveryTests {
    @Test func explicitFallbackIsRestrictedToConfirmedHosts() {
        #expect(CodexFocusRecovery.supportsExplicitFallback("com.openai.codex"))
        #expect(CodexFocusRecovery.supportsExplicitFallback("ru.yandex.desktop.yandex-browser"))
        #expect(!CodexFocusRecovery.supportsExplicitFallback("com.apple.Safari"))
        #expect(!CodexFocusRecovery.supportsExplicitFallback("ru.yandex.desktop.yandex-browser.helper"))
        #expect(!CodexFocusRecovery.supportsExplicitFallback("com.apple.Terminal"))
    }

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

    @Test func onlyTheHostNestedRendererDirectChildCanBeAccepted() {
        let host = URL(fileURLWithPath: "/Applications/ChatGPT.app")
        let renderer = host.appending(path: "Contents/Frameworks/Codex Framework.framework/Versions/159/Helpers/Codex (Renderer).app")
        let otherHost = URL(fileURLWithPath: "/Applications/ChatGPT.app.copy/Contents/Frameworks/Helpers/Codex (Renderer).app")
        let id = "com.openai.codex.helper.renderer"
        #expect(CodexFocusRecovery.rendererBelongsToHost(host: host, renderer: renderer, bundleID: id, parent: 42, expectedParent: 42))
        #expect(!CodexFocusRecovery.rendererBelongsToHost(host: host, renderer: otherHost, bundleID: id, parent: 42, expectedParent: 42))
        #expect(!CodexFocusRecovery.rendererBelongsToHost(host: host, renderer: renderer, bundleID: id, parent: 7, expectedParent: 42))
        #expect(!CodexFocusRecovery.rendererBelongsToHost(host: host, renderer: renderer, bundleID: "com.openai.codex.helper", parent: 42, expectedParent: 42))
    }

    @Test func activationOnlyUsesSupportedHintsWhileTheTargetIsActive() {
        var writes: [String] = []
        let result = CodexFocusRecovery.requestAccessibility(active: { true }, canSet: { $0 == "AXEnhancedUserInterface" }, enabled: { _ in false }, enable: { writes.append($0); return true })
        #expect(writes == ["AXEnhancedUserInterface"] && result.contains("AXManualAccessibility unsupported"))
        writes.removeAll()
        _ = CodexFocusRecovery.requestAccessibility(active: { false }, canSet: { _ in true }, enabled: { _ in false }, enable: { writes.append($0); return true })
        #expect(writes.isEmpty)
        _ = CodexFocusRecovery.requestAccessibility(active: { true }, canSet: { _ in false }, enabled: { _ in false }, enable: { writes.append($0); return true })
        #expect(writes.isEmpty)
        _ = CodexFocusRecovery.requestAccessibility(active: { true }, canSet: { _ in true }, enabled: { _ in true }, enable: { writes.append($0); return true })
        #expect(writes.isEmpty)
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
