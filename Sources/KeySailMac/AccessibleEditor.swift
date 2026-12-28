import AppKit
import ApplicationServices
import KeySailCore

/// Inspect the focused control, without requesting AXValue, page contents,
/// a URL, keyboard characters or any neighbouring field's contents.
@MainActor
enum AccessibleEditor {
    private static let attributes = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXIdentifierAttribute,
        kAXRoleDescriptionAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute,
        kAXTitleAttribute, kAXHelpAttribute, kAXEnabledAttribute, kAXIsEditableAttribute,
        "AXDOMIdentifier", "AXDOMClassList", "AXAutocompleteValue", "AXInputType",
        "AXProtectedContent", "AXIsPassword", "AXIsSecure", "AXReadOnly"
    ]

    private static func attributes(of field: AXUIElement, names: [String]) -> [String: Any]? {
        var result: CFArray?
        let outcome = AXUIElementCopyMultipleAttributeValues(field, names as CFArray, [], &result)
        if outcome == .notImplemented || outcome == .attributeUnsupported {
            // Some native controls implement individual attributes only.
            var values: [String: Any] = [:]
            for name in names {
                var value: CFTypeRef?
                switch AXUIElementCopyAttributeValue(field, name as CFString, &value) {
                case .success: values[name] = value
                case .attributeUnsupported, .noValue, .notImplemented: continue
                default: return nil
                }
            }
            return values
        }
        guard outcome == .success, let items = result as? [Any], items.count == names.count else { return nil }
        var values: [String: Any] = [:]
        for (name, value) in zip(names, items) {
            let item = value as CFTypeRef
            if CFGetTypeID(item) == CFNullGetTypeID() { continue }
            if CFGetTypeID(item) == AXValueGetTypeID() {
                let box = item as! AXValue
                if AXValueGetType(box) == .axError {
                    var error = AXError.failure
                    guard AXValueGetValue(box, .axError, &error),
                          error == .attributeUnsupported || error == .noValue || error == .notImplemented else { return nil }
                    continue
                }
            }
            values[name] = value
        }
        return values
    }

    /// Native controls can reject a bulk request containing an attribute
    /// they do not implement. Ask for the advertised subset of our fixed,
    /// metadata-only allowlist; never request AXValue/AXSelectedText.
    static func readAdvertisedMetadata(_ supported: Set<String>,
        expectedRole: String = kAXTextAreaRole, allowMissingLabels: Bool = true,
        read: (String) -> (AXError, Any?)) -> (values: [String: Any]?, reason: String) {
        guard supported.contains(kAXRoleAttribute) else { return (nil, "role-not-advertised") }
        var values: [String: Any] = [:]
        for name in attributes where supported.contains(name) {
            let (error, value) = read(name)
            switch error {
            case .success:
                if let value { values[name] = value }
            case .attributeUnsupported, .noValue, .notImplemented:
                continue
            case .failure where allowMissingLabels && [kAXIdentifierAttribute, kAXPlaceholderValueAttribute,
                                 kAXTitleAttribute, kAXDescriptionAttribute,
                                 kAXRoleDescriptionAttribute, kAXHelpAttribute].contains(name):
                // Telegram's confirmed native AXTextArea advertises optional
                // AppKit labels whose unset getters return -25200 rather than
                // noValue (observed identifier and placeholder). No value
                // exists to classify. Never skip a returned label, role,
                // subrole, editability or security/DOM/autofill flag; never
                // ignore a timeout, invalid element or other failure.
                continue
            default:
                // Do not ignore a failure on an advertised protection flag.
                // Only report the attribute name and error code, not its value.
                return (nil, "advertised-\(name)-\(error.rawValue)")
            }
        }
        guard values[kAXRoleAttribute] as? String == expectedRole else { return (nil, "unexpected-native-role") }
        return (values, "advertised")
    }

    private static func nativeAdvertisedMetadata(_ field: AXUIElement, role: String = kAXTextAreaRole, allowMissingLabels: Bool = true) -> (values: [String: Any]?, reason: String) {
        var raw: CFArray?
        let outcome = AXUIElementCopyAttributeNames(field, &raw)
        guard outcome == .success, let names = raw as? [String] else {
            return (nil, "attribute-names-\(outcome.rawValue)")
        }
        return readAdvertisedMetadata(Set(names), expectedRole: role, allowMissingLabels: allowMissingLabels) { name in
            var value: CFTypeRef?
            let error = AXUIElementCopyAttributeValue(field, name as CFString, &value)
            return (error, value)
        }
    }

    /// A failed broad metadata request must not reject an otherwise valid
    /// editor merely because it does not implement every optional AX name.
    /// Keep the original allowlist and require a verified ancestry and role;
    /// only confirmed native multiline controls may omit failed optional
    /// labels. Web and single-line controls remain strict.
    static func recoverMetadata(role: String?, surface: Container, bundleID: String,
        read: (String, Bool) -> (values: [String: Any]?, reason: String)) -> (values: [String: Any]?, reason: String) {
        guard let role, [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole, kAXGroupRole].contains(role),
              surface == .native || surface == .toolbar || surface == .web,
              role != kAXGroupRole || surface == .web else { return (nil, "metadata-unavailable-unverified") }
        // The native TextEdit and Telegram multiline controls are the two
        // confirmed cases. A generic app or a web renderer may use labels
        // to expose protected fields, so do not relax their errors.
        let allowMissingLabels = surface == .native && role == kAXTextAreaRole &&
            ["com.apple.textedit", "ru.keepcoder.telegram"].contains(bundleID.lowercased())
        return read(role, allowMissingLabels)
    }

    private static func recoveryMetadata(_ field: AXUIElement, bundleID: String, fast: Bool = false) -> (values: [String: Any]?, reason: String) {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(field, kAXRoleAttribute as CFString, &raw) == .success,
              let role = raw as? String else { return (nil, "metadata-role-unavailable") }
        let surface = container(field, fast: fast, spotlight: EditorAccess.spotlight(bundleID))
        return recoverMetadata(role: role, surface: surface, bundleID: bundleID) { role, relaxed in
            nativeAdvertisedMetadata(field, role: role, allowMissingLabels: relaxed)
        }
    }

    /// The browser's own toolbar, omnibox and Find UI are outside AXWebArea.
    /// No traversal of siblings or descendants, and no caching across navigations.
    enum Container { case web, native, toolbar, unknown, protected }
    private static func container(_ field: AXUIElement, fast: Bool = false, spotlight: Bool = false) -> Container {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(field, kAXParentAttribute as CFString, &raw) == .success else { return .unknown }
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(fast ? 24 : 50))
        var toolbar = false
        for _ in 0..<24 {
            guard ContinuousClock.now < deadline, let parent = raw,
                  CFGetTypeID(parent) == AXUIElementGetTypeID() else { return .unknown }
            let node = parent as! AXUIElement
            if fast { AXUIElementSetMessagingTimeout(node, 0.006) }
            guard let info = attributes(of: node, names: [kAXRoleAttribute, kAXSubroleAttribute, kAXParentAttribute]),
                  let role = info[kAXRoleAttribute] as? String else { return .unknown }
            if role == "AXWebArea" { return .web }
            if info[kAXSubroleAttribute] as? String == kAXSecureTextFieldSubrole { return .protected }
            if role == kAXToolbarRole { toolbar = true }
            if role == kAXWindowRole { return toolbar ? .toolbar : .native }
            if role == kAXApplicationRole { return spotlight ? .native : .unknown }
            raw = info[kAXParentAttribute] as CFTypeRef?
        }
        return .unknown
    }

    static func unprotected(_ values: [String: Any], bundleID: String = "", native: Bool = false, nativeToolbar: Bool = false) -> Bool {
        for key in [kAXEnabledAttribute, kAXIsEditableAttribute] where values[key] != nil {
            guard values[key] as? Bool == true else { return false }
        }
        for key in ["AXReadOnly", "AXProtectedContent", "AXIsPassword", "AXIsSecure"] where values[key] != nil {
            guard values[key] as? Bool == false else { return false }
        }
        if let subrole = values[kAXSubroleAttribute] {
            guard let name = subrole as? String, name != kAXSecureTextFieldSubrole else { return false }
        }
        let classes = values["AXDOMClassList"] as? [String] ?? []
        let labels = EditorAccess.queryMetadata(classes + attributes.compactMap { values[$0] as? String },
                                                bundleID: bundleID, native: native, nativeToolbar: nativeToolbar)
        return !ApplicationPolicy.sensitive(labels)
    }

    /// Metadata-only admission for a physical first key. A zero offset
    /// alone can mean "at the start of an existing draft".
    static func emptyComposer(_ values: [String: Any], bundleID: String,
                              web: Bool, compatibility: EditorCompatibility) -> Bool {
        guard unprotected(values), let role = values[kAXRoleAttribute] as? String,
              let count = values[kAXNumberOfCharactersAttribute] as? NSNumber, count.intValue == 0,
              let raw = values[kAXSelectedTextRangeAttribute] as CFTypeRef?,
              CFGetTypeID(raw) == AXValueGetTypeID() else { return false }
        let ax = raw as! AXValue
        var selected = CFRange()
        guard AXValueGetType(ax) == .cfRange, AXValueGetValue(ax, .cfRange, &selected),
              selected.location == 0, selected.length == 0 else { return false }
        let descriptions = attributes.compactMap { values[$0] as? String }
        let subrole = values[kAXSubroleAttribute] as? String
        guard ApplicationPolicy.safeField(bundleID: bundleID, automatic: true, multiline: role == kAXTextAreaRole,
                  subrole: subrole, metadata: descriptions, inWebArea: web, compatibility: compatibility),
              subrole != "AXSearchField", !descriptions.contains(where: {
                  let lower = $0.lowercased()
                  return ["search", "query", "поиск", "запрос", "найти", "искать", "адрес", "url"].contains(where: lower.contains)
              }) else { return false }
        if bundleID == "com.openai.codex" { return role == kAXTextAreaRole }
        guard web, compatibility != .standard, EditorAccess.nativeBrowser(bundleID),
              role == kAXTextAreaRole || role == kAXTextFieldRole ||
                (role == kAXGroupRole && values[kAXIsEditableAttribute] as? Bool == true) else { return false }
        // Require an explicit composer name, not merely a chat application's
        // domain, CSS class or its presence somewhere inside a web area.
        return [kAXDescriptionAttribute, kAXPlaceholderValueAttribute, kAXTitleAttribute].contains { key in
            guard let label = (values[key] as? String)?.lowercased() else { return false }
            let words = label.split(whereSeparator: { !$0.isLetter })
            return words.contains { ["message", "сообщение", "сообщения", "комментарий", "comment", "reply", "ответ"].contains($0) }
        }
    }

    static func canCapitalize(_ field: AXUIElement, bundleID: String, compatibility: EditorCompatibility) -> Bool {
        let position = [kAXSelectedTextRangeAttribute, kAXNumberOfCharactersAttribute]
        var values = attributes(of: field, names: attributes + position)
        if values == nil, var recovered = recoveryMetadata(field, bundleID: bundleID, fast: true).values {
            for name in position {
                var raw: CFTypeRef?
                guard AXUIElementCopyAttributeValue(field, name as CFString, &raw) == .success,
                      let raw else { return false }
                recovered[name] = raw
            }
            values = recovered
        }
        guard let values, unprotected(values),
              settable(kAXSelectedTextRangeAttribute, on: field) == true else { return false }
        let web = bundleID != "com.openai.codex" && container(field, fast: true) == .web
        return emptyComposer(values, bundleID: bundleID, web: web, compatibility: compatibility)
    }

    static func detachedFinderField(_ values: [String: Any], bundleID: String,
                                    ownerConfirmed: Bool, focused: Bool, canSelect: Bool,
                                    canReplace: Bool, canSetValue: Bool) -> Bool {
        guard EditorAccess.finder(bundleID), ownerConfirmed, focused,
              values[kAXRoleAttribute] as? String == kAXTextFieldRole,
              canSelect, canReplace, canSetValue,
              (values["AXDOMIdentifier"] as? String ?? "").isEmpty,
              (values["AXDOMClassList"] as? [String] ?? []).isEmpty else { return false }
        return unprotected(values, bundleID: bundleID) &&
            !EditorAccess.isSearchMetadata(subrole: values[kAXSubroleAttribute] as? String,
                metadata: attributes.compactMap { values[$0] as? String })
    }

    static func access(_ field: AXUIElement, bundleID: String, automatic: Bool,
                       compatibility: EditorCompatibility) -> EditorAccess? {
        assessment(field, bundleID: bundleID, automatic: automatic, compatibility: compatibility).access
    }

    private static func assessment(_ field: AXUIElement, bundleID: String, automatic: Bool,
                                   compatibility: EditorCompatibility) -> (access: EditorAccess?, reason: String) {
        // The native Telegram composer (confirmed AXTextArea in AXWindow)
        // rejects some requests for non-AppKit metadata. Use its advertised
        // properties, not special permission or relaxed protection rules.
        let telegram = bundleID.lowercased() == "ru.keepcoder.telegram" &&
            attributes(of: field, names: [kAXRoleAttribute])?[kAXRoleAttribute] as? String == kAXTextAreaRole &&
            container(field) == .native
        let systemField = (EditorAccess.spotlight(bundleID) || EditorAccess.finder(bundleID)) &&
            attributes(of: field, names: [kAXRoleAttribute])?[kAXRoleAttribute] as? String == kAXTextFieldRole &&
            [Container.native, .toolbar].contains(container(field, spotlight: EditorAccess.spotlight(bundleID)))
        let metadata: (values: [String: Any]?, reason: String)
        if telegram {
            metadata = nativeAdvertisedMetadata(field)
        } else if systemField {
            metadata = nativeAdvertisedMetadata(field, role: kAXTextFieldRole, allowMissingLabels: false)
        } else if let values = attributes(of: field, names: attributes) {
            metadata = (values, "bulk")
        } else {
            metadata = recoveryMetadata(field, bundleID: bundleID)
        }
        guard let values = metadata.values else { return (nil, metadata.reason) }
        guard let role = values[kAXRoleAttribute] as? String,
              [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole, kAXGroupRole].contains(role) else { return (nil, "unsupported-role") }
        let canSelect = settable(kAXSelectedTextRangeAttribute, on: field) == true
        let canReplace = settable(kAXSelectedTextAttribute, on: field) == true
        let subrole = values[kAXSubroleAttribute] as? String
        let descriptors = attributes.compactMap { values[$0] as? String }
        let dom = !((values["AXDOMIdentifier"] as? String ?? "").isEmpty) ||
            !((values["AXDOMClassList"] as? [String] ?? []).isEmpty)
        let desktop = ["com.openai.codex", "com.openai.chat"].contains(bundleID.lowercased())
        let spotlight = EditorAccess.spotlight(bundleID)
        let system = spotlight || EditorAccess.finder(bundleID)
        let webCandidate = system || ApplicationPolicy.isBrowser(bundleID) || desktop || !canReplace || dom ||
            role == kAXGroupRole || role == kAXComboBoxRole
        let container = telegram ? .native : (webCandidate ? container(field, spotlight: spotlight) : .unknown)
        let web = container == .web
        // Browser chrome can itself have a DOM-style identifier. A toolbar
        // is accepted as native only after its full ancestry reaches an
        // AXWindow without encountering AXWebArea. DOM labels still pass
        // the same credential/secure-field checks.
        let browserToolbar = container == .toolbar && EditorAccess.nativeBrowser(bundleID)
        // Finder's inline rename field is a floating native field editor,
        // not a descendant of the file-list AXWindow. The physical diagnostic
        // confirmed focused AXTextField and all three supported setters.
        var detached = false
        if EditorAccess.finder(bundleID), container == .unknown, role == kAXTextFieldRole {
            var pid: pid_t = 0
            let ownerConfirmed = AXUIElementGetPid(field, &pid) == .success &&
                NSRunningApplication(processIdentifier: pid)?.bundleIdentifier.map(EditorAccess.finder) == true &&
                NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
            let focused = attributes(of: field, names: [kAXFocusedAttribute])?[kAXFocusedAttribute] as? Bool == true
            detached = detachedFinderField(values, bundleID: bundleID, ownerConfirmed: ownerConfirmed,
                focused: focused, canSelect: canSelect, canReplace: canReplace,
                canSetValue: settable(kAXValueAttribute, on: field) == true)
        }
        guard container != .protected else { return (nil, "protected-ancestor") }
        let native = (container == .native || container == .toolbar || detached) && (!dom || browserToolbar) && automatic && compatibility != .standard
        guard !dom || web || browserToolbar else { return (nil, "unverified-dom") }
        guard unprotected(values, bundleID: bundleID, native: native, nativeToolbar: browserToolbar) else {
            if values[kAXEnabledAttribute] as? Bool == false { return (nil, "disabled") }
            if values[kAXIsEditableAttribute] as? Bool == false { return (nil, "not-editable") }
            return (nil, "protected-or-sensitive-metadata")
        }
        let canSetValue = automatic && (web || native) &&
            (role == kAXTextFieldRole || role == kAXComboBoxRole || ((web || desktop) && role == kAXTextAreaRole)) &&
            settable(kAXValueAttribute, on: field) == true
        var children: CFIndex = 0
        let leaf = canSetValue && (web || desktop) &&
            AXUIElementGetAttributeValueCount(field, kAXChildrenAttribute as CFString, &children) == .success &&
            children == 0
        // The populated Yandex new-tab query has a static-text child,
        // unlike its empty state. Inspect only roles (no values, no
        // descendants' text); never allow arbitrary rich DOM structures.
        let textOnlySearchArea = canSetValue && web && role == kAXTextAreaRole &&
            EditorAccess.nativeBrowser(bundleID) && EditorAccess.isSearchMetadata(subrole: subrole, metadata: descriptors) &&
            (1...8).contains(children) &&
            staticTextChildren(field, count: children)
        let permitted = EditorAccess(bundleID: bundleID, automatic: automatic, compatibility: compatibility,
            role: role, subrole: subrole, metadata: descriptors, inWebArea: web,
            editable: values[kAXIsEditableAttribute] as? Bool, canSelect: canSelect, canReplace: canReplace,
            native: native, canSetValue: canSetValue, leaf: leaf, nativeToolbar: browserToolbar,
            textOnlySearchArea: textOnlySearchArea)
        let reason = permitted == nil ? "policy-\(compatibility.rawValue)-native=\(native)-value=\(canSetValue)" :
            "admitted; leaf=\(leaf), textOnly=\(textOnlySearchArea)" + (metadata.reason == "advertised" ? "; metadata=advertised" : "") + (detached ? "; finder-inline" : "")
        return (permitted, reason)
    }

    private static func staticTextChildren(_ field: AXUIElement, count: CFIndex) -> Bool {
        guard (1...8).contains(count) else { return false }
        var result: CFArray?
        guard AXUIElementCopyAttributeValues(field, kAXChildrenAttribute as CFString, 0, count, &result) == .success,
              let nodes = result as? [AXUIElement], nodes.count == count else { return false }
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(32))
        for node in nodes {
            guard ContinuousClock.now < deadline else { return false }
            AXUIElementSetMessagingTimeout(node, 0.008)
            guard attributes(of: node, names: [kAXRoleAttribute])?[kAXRoleAttribute] as? String == kAXStaticTextRole
            else { return false }
        }
        // Verify that the structure did not change during inspection.
        var observed: CFIndex = 0
        return AXUIElementGetAttributeValueCount(field, kAXChildrenAttribute as CFString, &observed) == .success && observed == count
    }

    // Diagnostic reports capabilities only, never the contents or labels.
    static func report(_ field: AXUIElement, bundleID: String, compatibility: EditorCompatibility) -> String {
        let role = attributes(of: field, names: [kAXRoleAttribute])?[kAXRoleAttribute] as? String ?? "?"
        let surface = container(field)
        let whereAmI = surface == .web ? "web" : (surface == .toolbar ? "toolbar" : (surface == .native ? "native" : "?"))
        let selection = settable(kAXSelectedTextRangeAttribute, on: field)
        let value = settable(kAXValueAttribute, on: field)
        let result = assessment(field, bundleID: bundleID, automatic: true, compatibility: compatibility)
        let permitted = result.access
        let route: String
        if let permitted, permitted.canWriteQuery { route = "query" }
        else if let permitted, permitted.plainValue { route = "plain" }
        else if let permitted, permitted.verifiedKeyboardSuffix { route = "keyboard" }
        else if let permitted, !permitted.browserSearch,
                permitted.write(original: "туув", replacement: "need", tokenEdit: true) == .selection { route = "selection" }
        else { route = "unavailable" }
        let replacement = settable(kAXSelectedTextAttribute, on: field) == true
        return "\(bundleID), \(role), \(whereAmI), range=\(selection == true), value=\(value == true), replace=\(replacement), route=\(route); check=\(result.reason)"
    }

    private static func settable(_ attribute: String, on element: AXUIElement) -> Bool? {
        var result: DarwinBoolean = false
        switch AXUIElementIsAttributeSettable(element, attribute as CFString, &result) {
        case .success: return result.boolValue
        case .attributeUnsupported: return false
        default: return nil
        }
    }
}
