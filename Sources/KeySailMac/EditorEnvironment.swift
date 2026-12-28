import AppKit
import Carbon
import KeySailCore

/// OS boundary. Controller tests supply private controls with no TCC requests,
/// system source switches, keyboard posting or access to other applications.
@MainActor
protocol EditorEnvironment {
    var trusted: Bool { get }
    var secure: Bool { get }
    var front: (pid: pid_t, bundle: String)? { get }
    var language: InputLanguage? { get }
    func select(_ language: InputLanguage) -> InputSourceController.Change?
    func restore(_ change: InputSourceController.Change)
    func focused(_ pid: pid_t, timeout: Float) -> AXUIElement?
    func access(_ field: AXUIElement, bundleID: String, automatic: Bool,
                compatibility: EditorCompatibility) -> EditorAccess?
    func attribute(_ name: String, on field: AXUIElement) -> CFTypeRef?
    func read(_ name: String, on field: AXUIElement, range: AXValue, result: inout CFTypeRef?) -> AXError
    func write(_ name: String, on field: AXUIElement, value: CFTypeRef) -> AXError
    func quiet(since: TimeInterval) -> Bool
    func pointerQuiet(since: TimeInterval) -> Bool
    var keyboardEditingAvailable: Bool { get }
    func keyboardSelectSuffix(_ length: Int, pid: pid_t) -> Bool
    func keyboardReplaceSelection(_ text: String, pid: pid_t) -> Bool
    func keyboardCollapseRight(pid: pid_t) -> Bool
}

extension EditorEnvironment {
    var keyboardEditingAvailable: Bool { false }
    func keyboardSelectSuffix(_ length: Int, pid: pid_t) -> Bool { false }
    func keyboardReplaceSelection(_ text: String, pid: pid_t) -> Bool { false }
    func keyboardCollapseRight(pid: pid_t) -> Bool { false }
}

@MainActor
struct MacEditorEnvironment: EditorEnvironment {
    var trusted: Bool { AXIsProcessTrusted() }
    var secure: Bool { IsSecureEventInputEnabled() }
    var language: InputLanguage? { InputSourceController.selectedLanguage() }
    var front: (pid: pid_t, bundle: String)? {
        guard let app = NSWorkspace.shared.frontmostApplication, let bundle = app.bundleIdentifier else { return nil }
        return (app.processIdentifier, bundle.lowercased())
    }
    func select(_ language: InputLanguage) -> InputSourceController.Change? {
        InputSourceController.select(language)
    }
    func restore(_ change: InputSourceController.Change) { InputSourceController.restore(change) }
    func focused(_ pid: pid_t, timeout: Float) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        guard let element = attribute(kAXFocusedUIElementAttribute, on: app),
              CFGetTypeID(element) == AXUIElementGetTypeID() else { return nil }
        let field = element as! AXUIElement
        AXUIElementSetMessagingTimeout(field, 0.075)
        return field
    }
    func access(_ field: AXUIElement, bundleID: String, automatic: Bool,
                compatibility: EditorCompatibility) -> EditorAccess? {
        AccessibleEditor.access(field, bundleID: bundleID, automatic: automatic, compatibility: compatibility)
    }
    func attribute(_ name: String, on field: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(field, name as CFString, &value) == .success ? value : nil
    }
    func read(_ name: String, on field: AXUIElement, range: AXValue, result: inout CFTypeRef?) -> AXError {
        AXUIElementCopyParameterizedAttributeValue(field, name as CFString, range, &result)
    }
    func write(_ name: String, on field: AXUIElement, value: CFTypeRef) -> AXError {
        AXUIElementSetAttributeValue(field, name as CFString, value)
    }
    func quiet(since start: TimeInterval) -> Bool {
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) >= elapsed && pointerQuiet(since: start)
    }
    var keyboardEditingAvailable: Bool { trusted && !secure && CGPreflightPostEventAccess() }
    private func keyboardEvents(_ keys: [(CGKeyCode, CGEventFlags, String?)], pid: pid_t) -> Bool {
        guard keyboardEditingAvailable, front?.pid == pid, !keys.isEmpty,
              let source = CGEventSource(stateID: .privateState) else { return false }
        // Create the entire bounded sequence before posting. No clipboard,
        // global HID writes or keyboard events from other processes.
        var events: [(CGEvent, String?)] = []
        for (code, flags, text) in keys {
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return false }
                event.flags = flags
                event.setIntegerValueField(.eventSourceUserData, value: WordBoundaryMonitor.ownEvent)
                if let text, text.utf16.count != 1 { return false }
                events.append((event, text))
            }
        }
        guard keyboardEditingAvailable, front?.pid == pid else { return false }
        for (event, text) in events {
            if let text {
                let units = Array(text.utf16)
                units.withUnsafeBufferPointer { buffer in
                    event.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress!)
                    event.postToPid(pid)
                }
            } else { event.postToPid(pid) }
        }
        return true
    }
    func keyboardSelectSuffix(_ length: Int, pid: pid_t) -> Bool {
        guard (1...40).contains(length) else { return false }
        return keyboardEvents(Array(repeating: (CGKeyCode(kVK_LeftArrow), .maskShift, nil), count: length), pid: pid)
    }
    func keyboardReplaceSelection(_ text: String, pid: pid_t) -> Bool {
        guard !text.isEmpty, text.utf16.count <= 40 else { return false }
        // One Unicode key per character: some browser editors discard the
        // remaining characters of a multi-character keyboard event.
        return keyboardEvents(text.map { (CGKeyCode(0), [], String($0)) }, pid: pid)
    }
    func keyboardCollapseRight(pid: pid_t) -> Bool {
        keyboardEvents([(CGKeyCode(kVK_RightArrow), [], nil)], pid: pid)
    }
    func pointerQuiet(since start: TimeInterval) -> Bool {
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        return [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown].allSatisfy {
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) >= elapsed
        }
    }
}
