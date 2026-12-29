import AppKit
import Carbon
import Darwin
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
    private static var codexActivation = CodexFocusRecovery.ActivationGate()
    private static var codexActivationStatus = "не запрашивалась"
    private static var yandexActivation = CodexFocusRecovery.ActivationGate()
    private static var yandexActivationStatus = "не запрашивалась"
    var front: (pid: pid_t, bundle: String)? {
        // Spotlight is an overlay: NSWorkspace can still report the app
        // underneath it. Prefer the actual system AX focus only for this
        // exact Apple process; never route an edit into the underlying app.
        guard trusted, !secure else { return nil }
        // macOS 27 hosts Spotlight in Campo (confirmed through live AX
        // focus), while older versions use the standalone Spotlight app.
        if ["com.apple.Spotlight", "com.apple.campo"].contains(where: {
            !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty
        }) {
            if let app = systemFocusedElement(kAXFocusedApplicationAttribute), let actual = owner(of: app) {
                if EditorAccess.spotlight(actual.bundle) { return actual }
            } else if let field = systemFocusedField(), let actual = owner(of: field),
                      EditorAccess.spotlight(actual.bundle) { return actual }
        }
        guard let app = NSWorkspace.shared.frontmostApplication, let bundle = app.bundleIdentifier else { return nil }
        return (app.processIdentifier, bundle.lowercased())
    }
    func select(_ language: InputLanguage) -> InputSourceController.Change? {
        InputSourceController.select(language)
    }
    func restore(_ change: InputSourceController.Change) { InputSourceController.restore(change) }
    private func owner(of field: AXUIElement) -> (pid: pid_t, bundle: String)? {
        var owner: pid_t = 0
        guard AXUIElementGetPid(field, &owner) == .success,
              let app = NSRunningApplication(processIdentifier: owner),
              let bundle = app.bundleIdentifier else { return nil }
        return (owner, bundle.lowercased())
    }
    private func rawOwner(of element: AXUIElement) -> pid_t? {
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success && pid > 0 ? pid : nil
    }

    private func ownsCodexField(_ field: AXUIElement, host pid: pid_t) -> Bool {
        guard let actual = rawOwner(of: field) else { return false }
        if actual == pid { return true }
        guard let host = NSRunningApplication(processIdentifier: pid),
              host.bundleIdentifier?.lowercased() == "com.openai.codex", let hostURL = host.bundleURL else { return false }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(actual, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_ppid == UInt32(pid) else { return false }
        let capacity = Int(MAXPATHLEN) * 4
        var path = [CChar](repeating: 0, count: capacity)
        guard proc_pidpath(actual, &path, UInt32(capacity)) > 0 else { return false }
        let executable = URL(fileURLWithPath: String(decoding: path.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
        let renderer = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard CodexFocusRecovery.rendererBelongsToHost(host: hostURL, renderer: renderer,
                bundleID: Bundle(url: renderer)?.bundleIdentifier, parent: Int32(info.pbi_ppid), expectedParent: pid),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
        return true
    }

    private func systemFocusedField() -> AXUIElement? { systemFocusedElement(kAXFocusedUIElementAttribute) }
    private func systemFocusedElement(_ attributeName: String) -> AXUIElement? {
        guard trusted, !secure else { return nil }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.04)
        guard let raw = attribute(attributeName, on: system),
              CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }
    /// One explicitly requested diagnostic. No values, labels, window
    /// titles, text, or identifiers of individual controls are collected.
    func systemFocusReport() -> String {
        guard trusted, !secure else { return "AX недоступен или защищённый ввод" }
        func probe(_ element: AXUIElement, _ key: String) -> String {
            var raw: CFTypeRef?
            let error = AXUIElementCopyAttributeValue(element, key as CFString, &raw)
            guard error == .success, let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else {
                return "ошибка \(error.rawValue)"
            }
            let child = raw as! AXUIElement
            AXUIElementSetMessagingTimeout(child, 0.1)
            let bundle = owner(of: child)?.bundle ?? "неизвестный владелец"
            let role = attribute(kAXRoleAttribute, on: child) as? String ?? "?"
            let focused = attribute(kAXFocusedAttribute, on: child) as? Bool
            var range = DarwinBoolean(false)
            let rangeError = AXUIElementIsAttributeSettable(child, kAXSelectedTextRangeAttribute as CFString, &range)
            var value = DarwinBoolean(false)
            let valueError = AXUIElementIsAttributeSettable(child, kAXValueAttribute as CFString, &value)
            var replacement = DarwinBoolean(false)
            let replaceError = AXUIElementIsAttributeSettable(child, kAXSelectedTextAttribute as CFString, &replacement)
            return "\(bundle)/\(role), focus=\(focused.map(String.init) ?? "?"), range=\(rangeError == .success && range.boolValue), value=\(valueError == .success && value.boolValue), replace=\(replaceError == .success && replacement.boolValue)"
        }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.2)
        let workspace = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?"
        let active = probe(system, kAXFocusedApplicationAttribute)
        let focused = probe(system, kAXFocusedUIElementAttribute)
        let candidates = ["com.apple.Spotlight", "com.apple.campo", "com.apple.finder", "com.apple.controlcenter", "com.apple.systemuiserver"]
        let details = candidates.compactMap { id -> String? in
            guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).first else { return nil }
            let app = AXUIElementCreateApplication(running.processIdentifier)
            AXUIElementSetMessagingTimeout(app, 0.1)
            return "\(id): " + probe(app, kAXFocusedUIElementAttribute)
        }
        var report = ["Workspace: " + workspace, "AX app: " + active, "AX field: " + focused] + details
        let recoverable = CodexFocusRecovery.supportsExplicitFallback(workspace)
        if recoverable, let app = NSWorkspace.shared.frontmostApplication {
            let target = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(target, 0.1)
            let codex = workspace.lowercased() == "com.openai.codex"
            let name = codex ? "Codex" : "Yandex"
            report.append("\(name) app field: " + probe(target, kAXFocusedUIElementAttribute))
            report.append("\(name) AX window: " + probe(target, kAXFocusedWindowAttribute))
            if let field = elementAttribute(kAXFocusedUIElementAttribute, on: target) {
                let owns = codex ? ownsCodexField(field, host: app.processIdentifier) : rawOwner(of: field) == app.processIdentifier
                report.append("\(name) field owner verified: " + String(owns))
            }
            report.append("\(name) AX activation: " + (codex ? Self.codexActivationStatus : Self.yandexActivationStatus))
        }
        return report.joined(separator: "\n")
    }
    func focused(_ pid: pid_t, timeout: Float) -> AXUIElement? {
        if let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
           EditorAccess.spotlight(bundle) || EditorAccess.finder(bundle) {
            if let field = systemFocusedField(), owner(of: field)?.pid == pid {
                AXUIElementSetMessagingTimeout(field, 0.075)
                return field
            }
            // A Spotlight overlay must be the actual system focused element.
            if EditorAccess.spotlight(bundle) {
                guard let actual = systemFocusedElement(kAXFocusedApplicationAttribute),
                      owner(of: actual)?.pid == pid else { return nil }
            }
        }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier?.lowercased() ?? ""
        let codex = bundle == "com.openai.codex"
        let yandex = bundle == "ru.yandex.desktop.yandex-browser"
        func owns(_ field: AXUIElement) -> Bool {
            if codex { return ownsCodexField(field, host: pid) }
            if yandex { return rawOwner(of: field) == pid }
            return owner(of: field)?.pid == pid
        }
        if let field = elementAttribute(kAXFocusedUIElementAttribute, on: app) {
            let sameOwner = owns(field)
            // A helper field must also affirm focus; ordinary host fields
            // retain the established route and later admission checks.
            if sameOwner, !codex || rawOwner(of: field) == pid || attribute(kAXFocusedAttribute, on: field) as? Bool == true {
                AXUIElementSetMessagingTimeout(field, 0.075)
                return field
            }
        }
        // Chromium-backed editors may temporarily omit the application-level
        // focused element. Recover only explicitly reported focus in a known
        // host, with the original field admission and protected-input checks.
        // Do not run these slower probes inside the first-letter or early tap.
        guard CodexFocusRecovery.supportsExplicitFallback(bundle), timeout >= 0.04 else { return nil }
        func active() -> Bool {
            trusted && !secure && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        }
        let recovered = CodexFocusRecovery.choose(active: active, system: { systemFocusedField() },
            focusedWindow: { elementAttribute(kAXFocusedWindowAttribute, on: app) },
            focusedIn: { window in
                AXUIElementSetMessagingTimeout(window, timeout)
                guard attribute(kAXRoleAttribute, on: window) as? String == kAXWindowRole else { return nil }
                return elementAttribute(kAXFocusedUIElementAttribute, on: window)
            }, owns: owns, isFocused: { field in
                AXUIElementSetMessagingTimeout(field, timeout)
                return attribute(kAXFocusedAttribute, on: field) as? Bool == true
            })
        if let recovered {
            AXUIElementSetMessagingTimeout(recovered, 0.075)
            return recovered
        }
        // Chromium-family assistive integration is opt-in via the target's
        // advertised setter. Never change OS permissions, force a different
        // app's settings, or do this from the latency-sensitive first-key tap.
        // A missing field is still a rejected edit; a later physical key may
        // use the ordinary verified route once the renderer exposes focus.
        if active(), (codex ? Self.codexActivation.take(pid) : Self.yandexActivation.take(pid)) {
            let status = CodexFocusRecovery.requestAccessibility(active: active, canSet: { name in
                var settable = DarwinBoolean(false)
                return AXUIElementIsAttributeSettable(app, name as CFString, &settable) == .success && settable.boolValue
            }, enabled: { name in attribute(name, on: app) as? Bool == true }, enable: { name in
                AXUIElementSetAttributeValue(app, name as CFString, kCFBooleanTrue) == .success
            })
            if codex { Self.codexActivationStatus = status }
            else { Self.yandexActivationStatus = status }
        }
        return nil
    }

    private func elementAttribute(_ name: String, on element: AXUIElement) -> AXUIElement? {
        guard trusted, !secure, let raw = attribute(name, on: element),
              CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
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
