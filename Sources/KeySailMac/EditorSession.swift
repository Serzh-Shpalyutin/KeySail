import AppKit
import ApplicationServices
import KeySailCore

struct EditorContext {
    let pid: pid_t
    let bundleID: String
    let automatic: Bool
    let field: AXUIElement
    let access: EditorAccess
    let selection: TextSpan
}

/// Live admission and bounded reads, shared by every route and undo.
@MainActor
final class EditorSession {
    let editor: any EditorEnvironment
    var appPolicy = ApplicationPolicy()
    private let available: () -> Bool
    private let effectiveAutomatic: (AppFeature) -> Bool

    init(editor: any EditorEnvironment, available: @escaping () -> Bool,
         effectiveAutomatic: @escaping (AppFeature) -> Bool) {
        self.editor = editor
        self.available = available
        self.effectiveAutomatic = effectiveAutomatic
    }

    func focusedContext(automatic: Bool = false, anchorOnly: Bool = false) -> EditorContext? {
        guard available(), editor.trusted, !editor.secure, let app = editor.front,
              app.pid != ProcessInfo.processInfo.processIdentifier, appPolicy.permitsAny(in: app.bundle),
              !automatic || AppFeature.automaticFeatures.contains(where: effectiveAutomatic) else { return nil }
        let bundle = app.bundle
        guard let field = editor.focused(app.pid, timeout: automatic ? 0.04 : 0.15),
              let access = editor.access(field, bundleID: bundle, automatic: automatic,
                    compatibility: appPolicy.compatibility(in: bundle)),
              let selection = range(on: field), !editor.secure else { return nil }
        if access.queryOnly {
            guard effectiveAutomatic(.layout) || (access.systemSearch && EditorAccess.spotlight(bundle) && effectiveAutomatic(.capitalization)),
                  (0...SearchTransaction.limit).contains(selection.location),
                  selection.length <= SearchTransaction.limit - selection.location else { return nil }
            // Omniboxes and search boxes select completion text as the user
            // types. Capture its start on the physical Space, but never
            // edit while a nonempty selection remains. The ordinary Space
            // must first replace the selected completion in the editor.
            if anchorOnly {
                if selection.length > 0 {
                    guard characterCount(on: field) == selection.location + selection.length else { return nil }
                }
            } else {
                guard selection.length == 0, characterCount(on: field) == selection.location else { return nil }
            }
        }
        return EditorContext(pid: app.pid, bundleID: bundle, automatic: automatic,
                       field: field, access: access, selection: selection)
    }

    func sameField(_ context: EditorContext) -> Bool {
        guard let current = focusedContext(automatic: context.automatic) else { return false }
        return current.pid == context.pid && current.bundleID == context.bundleID && current.access == context.access && CFEqual(current.field, context.field)
    }

    func sameFocus(_ context: EditorContext, selection: TextSpan) -> Bool {
        guard let current = focusedContext(automatic: context.automatic, anchorOnly: context.access.systemSearch && selection.length > 0) else { return false }
        return current.pid == context.pid && current.bundleID == context.bundleID && current.access == context.access && CFEqual(current.field, context.field) && current.selection == selection
    }

    func sameApplication(_ context: EditorContext) -> Bool {
        guard editor.trusted, !editor.secure, let app = editor.front else { return false }
        return app.pid == context.pid && app.bundle == context.bundleID
    }

    func sameFocusedElement(_ context: EditorContext) -> Bool {
        guard sameApplication(context),
              let element = editor.focused(context.pid, timeout: 0.04) else { return false }
        return CFEqual(element, context.field)
    }

    func characterCount(on field: AXUIElement) -> Int? {
        guard editor.trusted, !editor.secure else { return nil }
        if let n = (copy(kAXNumberOfCharactersAttribute, from: field) as? NSNumber)?.intValue { return n }
        // A confirmed native system query/name may expose its value but not
        // AXNumberOfCharacters. Never request it from an unverified control.
        guard let app = editor.front, EditorAccess.spotlight(app.bundle) || EditorAccess.finder(app.bundle),
              let current = editor.focused(app.pid, timeout: 0.04), CFEqual(current, field),
              let access = editor.access(field, bundleID: app.bundle, automatic: true,
                  compatibility: appPolicy.compatibility(in: app.bundle)),
              access.systemSearch || access.systemFilename,
              let value = copy(kAXValueAttribute, from: field) as? String, !editor.secure,
              value.utf16.count <= ManualEditPlanner.lookBehind else { return nil }
        return value.utf16.count
    }

    func copy(_ attribute: String, from element: AXUIElement) -> CFTypeRef? {
        guard editor.trusted, !editor.secure else { return nil }
        return editor.attribute(attribute, on: element)
    }

    func range(on element: AXUIElement) -> TextSpan? {
        guard let data = copy(kAXSelectedTextRangeAttribute, from: element),
              CFGetTypeID(data) == AXValueGetTypeID() else { return nil }
        var result = CFRange()
        let value = data as! AXValue
        guard AXValueGetType(value) == .cfRange, AXValueGetValue(value, .cfRange, &result),
              result.location >= 0, result.length >= 0, result.location <= Int.max - result.length else { return nil }
        return TextSpan(location: result.location, length: result.length)
    }

    func axRange(_ span: TextSpan) -> AXValue? {
        var value = CFRange(location: span.location, length: span.length)
        return AXValueCreate(.cfRange, &value)
    }

    func write(_ attribute: String, on field: AXUIElement, value: CFTypeRef) -> AXError {
        guard available(), editor.trusted, !editor.secure else { return .apiDisabled }
        return editor.write(attribute, on: field, value: value)
    }

    func setRange(_ span: TextSpan, on element: AXUIElement) -> Bool {
        guard editor.trusted, !editor.secure, let value = axRange(span) else { return false }
        return write(kAXSelectedTextRangeAttribute, on: element, value: value) == .success
    }

    func systemQueryAllowsRange(_ query: String, span: TextSpan, field: AXUIElement) -> Bool {
        guard let selection = range(on: field), selection.location <= query.utf16.count,
              selection.length == query.utf16.count - selection.location,
              span.location >= 0, span.length <= selection.location - span.location else { return false }
        // Exclude the selected suggestion; it may be a path or a filename.
        return SearchTransaction.accepts((query as NSString).substring(to: selection.location))
    }

    func string(in element: AXUIElement, span: TextSpan, limit: Int = ManualEditPlanner.maxSelection) -> String? {
        guard editor.trusted, !editor.secure, let value = axRange(span) else { return nil }
        var unsupported = false
        func parameterized(_ attribute: String) -> CFTypeRef? {
            var response: CFTypeRef?
            guard editor.trusted, !editor.secure else { return nil }
            switch editor.read(attribute, on: element, range: value, result: &response) {
            case .success: return response
            case .parameterizedAttributeUnsupported, .attributeUnsupported, .notImplemented, .noValue:
                unsupported = true
                return nil
            default: return nil
            }
        }
        let ranged = EditorAccess.read(span, limit: limit, plain: {
            parameterized(kAXStringForRangeParameterizedAttribute) as? String
        }, attributed: {
            guard unsupported else { return nil }
            return (parameterized(kAXAttributedStringForRangeParameterizedAttribute) as? NSAttributedString)?.string
        })
        if let ranged { return ranged }
        guard unsupported, span.length > 0, span.location >= 0,
              let bundle = editor.front?.bundle,
              let access = editor.access(element, bundleID: bundle, automatic: true,
                    compatibility: appPolicy.compatibility(in: bundle)),
              access.browserSearch || access.plainValue || access.verifiedKeyboardSuffix || access.systemFilename,
              let count = characterCount(on: element),
              (1...(access.browserSearch ? SearchTransaction.limit : ManualEditPlanner.lookBehind)).contains(count),
              span.location <= count - span.length,
              let query = copy(kAXValueAttribute, from: element) as? String,
              query.utf16.count == count,
              access.systemSearch ? systemQueryAllowsRange(query, span: span, field: element) : access.browserSearch ? SearchTransaction.accepts(query) : query.unicodeScalars.allSatisfy({
                  (65...90).contains($0.value) || (97...122).contains($0.value) ||
                  (1040...1103).contains($0.value) || $0 == "ё" || $0 == "Ё" ||
                  " \u{00a0}.,!?;:'-".unicodeScalars.contains($0) ||
                  (access.verifiedKeyboardSuffix && "[]{}\"<>".unicodeScalars.contains($0))
              }), !editor.secure else { return nil }
        return (query as NSString).substring(with: NSRange(location: span.location, length: span.length))
    }
}
