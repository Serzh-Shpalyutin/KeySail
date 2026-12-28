import Foundation

/// A route is selected before moving the caret. Never chain two writes after
/// an ambiguous acknowledgement from an editor.
public struct EditorAccess: Equatable, Sendable {
    public enum Write: Equatable, Sendable { case selection, unicode }
    public let delayed: Bool
    public let inWebArea: Bool
    public let compatibility: EditorCompatibility
    public let queryOnly: Bool
    public let browserSearch: Bool
    public let canWriteQuery: Bool
    public let systemSearch: Bool
    public let systemFilename: Bool
    public var layoutOnly: Bool { queryOnly || systemFilename }

    public static func spotlight(_ bundleID: String) -> Bool {
        ["com.apple.spotlight", "com.apple.campo"].contains(bundleID.lowercased())
    }
    public static func finder(_ bundleID: String) -> Bool { bundleID.lowercased() == "com.apple.finder" }
    private let direct: Bool
    /// These editors may report an AX selection after the renderer has
    /// already collapsed it. A posted keystroke has no target text range.
    public let remote: Bool
    public let plainValue: Bool
    public let verifiedKeyboardSuffix: Bool

    /// Recognized native search controls only, never arbitrary address fields.
    public static func nativeBrowser(_ bundleID: String) -> Bool {
        ["com.apple.safari", "com.apple.safaritechnologypreview", "com.google.chrome",
         "com.google.chrome.beta", "com.google.chrome.canary", "org.chromium.chromium",
         "ru.yandex.desktop.yandex-browser", "com.brave.browser", "com.microsoft.edgemac",
         "com.vivaldi.vivaldi", "com.operasoftware.opera"].contains(bundleID.lowercased())
    }

    public static func queryMetadata(_ metadata: [String], bundleID: String,
                                     native: Bool, nativeToolbar: Bool = false) -> [String] {
        guard native, nativeBrowser(bundleID) else { return metadata }
        let labels = ["умная строка", "умная адресная строка", "smartbox", "smart box",
                      "адресная строка и строка поиска", "адресная строка и поиск",
                      "введите адрес или поисковый запрос", "введите запрос или адрес", "address and search bar",
                      "search or type url", "search or enter address", "address and search field",
                      "address and search", "поле смарт-поиска", "smart search field",
                      "поиск или имя сайта", "search or enter website name",
                      "web_browser_address_and_search_field", "omnibox"]
        let toolbarLabels = ["адресная строка", "строка адреса", "адресная и поисковая строка",
                             "поисковая и адресная строка", "address bar", "location bar", "url bar", "url field"]
        return metadata.map { value in
            let label = value.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return (labels.contains(label) || (nativeToolbar && toolbarLabels.contains(label))) ? "BrowserSearch" : value
        }
    }

    public static func isSearchMetadata(subrole: String?, metadata: [String]) -> Bool {
        ApplicationPolicy.isSearch(subrole, metadata) ||
            metadata.contains { $0.lowercased().contains("запрос") }
    }

    public init?(bundleID: String, automatic: Bool, compatibility: EditorCompatibility,
                 role: String, subrole: String?, metadata: [String], inWebArea: Bool,
                 editable: Bool?, canSelect: Bool, canReplace: Bool,
                 native: Bool = false, canSetValue: Bool = false, leaf: Bool = false, nativeToolbar: Bool = false, textOnlySearchArea: Bool = false) {
        let single = role == "AXTextField" || role == "AXComboBox"
        let metadata = Self.queryMetadata(metadata, bundleID: bundleID, native: native && !inWebArea && single, nativeToolbar: nativeToolbar)
        let search = Self.isSearchMetadata(subrole: subrole, metadata: metadata)
        let systemQuery = automatic && native && !inWebArea && compatibility != .standard && single && canSetValue && canSelect &&
            (Self.spotlight(bundleID) || Self.finder(bundleID)) &&
            (search || (Self.spotlight(bundleID) && metadata.contains(where: { $0.lowercased() == "spotlight" }))) &&
            !ApplicationPolicy.sensitive([subrole ?? ""] + metadata)
        let filename = automatic && native && !inWebArea && Self.finder(bundleID) &&
            role == "AXTextField" && !search && canSelect && (canReplace || canSetValue) &&
            !metadata.contains(where: { ["pathtextfield", "path", "go to folder", "переход к папке"].contains($0.lowercased()) })
        let nativeQuery = native && !inWebArea && automatic && compatibility != .standard &&
            Self.nativeBrowser(bundleID) && single && canSetValue &&
            (metadata.contains("BrowserSearch") || (bundleID.lowercased() == "ru.yandex.desktop.yandex-browser" && search) || nativeToolbar) && !ApplicationPolicy.sensitive([subrole ?? ""] + metadata)
        // Ordinary native text fields (e.g. messenger composer) may expose
        // AXValue but not the AXSelectedText setter. This is not a browser
        // omnibox or a structured document: permit a bounded plain edit.
        let nativePlain = automatic && native && !inWebArea && !ApplicationPolicy.isBrowser(bundleID) &&
            role == "AXTextField" && canSetValue && compatibility != .standard && !search && !Self.finder(bundleID) && !Self.spotlight(bundleID)
        let keyboardCandidate = automatic && compatibility != .standard && !search &&
            (nativePlain || role == "AXTextArea" || (inWebArea && (role == "AXTextField" || (role == "AXGroup" && editable == true))))
        guard editable != false, canSelect || keyboardCandidate || (automatic && canSetValue && search && (inWebArea || nativeQuery)),
              (nativeQuery || systemQuery) || ApplicationPolicy.safeField(bundleID: bundleID, automatic: automatic,
                  multiline: role == "AXTextArea", subrole: subrole, metadata: metadata,
                  inWebArea: inWebArea, compatibility: compatibility) else { return nil }
        // No generic fallback into Spotlight actions or result rows. Finder
        // must expose a native editable control, not a selected file row.
        guard !Self.spotlight(bundleID) || systemQuery,
              !Self.finder(bundleID) || !automatic || systemQuery || filename else { return nil }
        switch role {
        case "AXTextField", "AXTextArea": break
        case "AXComboBox":
            guard compatibility != .standard,
                  nativeQuery || systemQuery || subrole == "AXSearchField" ||
                    (inWebArea && (editable == true || ApplicationPolicy.isSearch(subrole, metadata))) else { return nil }
        case "AXGroup":
            guard inWebArea, editable == true, compatibility != .standard else { return nil }
        default: return nil
        }
        let web = inWebArea && compatibility != .standard
        // New-tab search boxes can be text areas, not native text fields.
        let webQuery = web && automatic && search &&
            (single || role == "AXTextArea" || role == "AXGroup") &&
            ApplicationPolicy.isBrowser(bundleID)
        guard nativeQuery || systemQuery || filename || canReplace || web || keyboardCandidate || compatibility == .enhanced else { return nil }
        systemSearch = systemQuery
        systemFilename = filename
        queryOnly = systemQuery || nativeQuery || (webQuery && canSetValue && !single)
        browserSearch = systemQuery || nativeQuery || (web && search && (single || role == "AXTextArea" || role == "AXGroup"))
        // Some browser search text areas expose AXStaticText children for
        // their rendered characters. They are not structured editors.
        canWriteQuery = browserSearch && canSetValue && (single ||
            (role == "AXTextArea" && (leaf || (webQuery && textOnlySearchArea))))
        self.compatibility = compatibility
        self.inWebArea = inWebArea
        direct = canSelect && canReplace
        let desktop = ["com.openai.codex", "com.openai.chat"].contains(bundleID.lowercased())
        remote = inWebArea || ApplicationPolicy.isBrowser(bundleID) || desktop || systemQuery
        // Never set the value of a document/structured editor. Blink can
        // replace its entire DOM with innerText without notifying the site.
        plainValue = nativePlain || (automatic && remote && leaf && canSetValue && !browserSearch &&
            compatibility != .standard && (role == "AXTextField" || role == "AXTextArea"))
        verifiedKeyboardSuffix = keyboardCandidate && !queryOnly && !browserSearch && (remote || !direct)
        delayed = remote || plainValue || verifiedKeyboardSuffix || systemFilename || compatibility == .enhanced
    }

    /// The fallback only replaces a short RU/EN token. Both directions must be
    /// eligible so a confirmed correction can be undone through the same route.
    public func write(original: String, replacement: String, tokenEdit: Bool,
                      preferred: Write? = nil, canPostUnicode: Bool = true) -> Write? {
        guard !queryOnly else { return nil }
        if remote { return direct ? .selection : nil }
        let unicode = tokenEdit && canPostUnicode && compatibility != .standard &&
            Self.token(original) && Self.token(replacement)
        // Alternative keyboard insertion is restricted to native editors.
        if preferred == .selection, direct { return .selection }
        if preferred == .unicode, unicode { return .unicode }
        if unicode && (compatibility == .enhanced || !direct) { return .unicode }
        return direct ? .selection : (unicode ? .unicode : nil)
    }

    private static func token(_ text: String) -> Bool {
        guard (1...20).contains(text.utf16.count), text.contains(where: \.isLetter) else { return false }
        return text.unicodeScalars.allSatisfy {
            (65...90).contains($0.value) || (97...122).contains($0.value) ||
            (1040...1103).contains($0.value) || $0 == "ё" || $0 == "Ё" ||
            "[];',.{}:\"<>".unicodeScalars.contains($0)
        }
    }

    /// Browsers may render the just-inserted trailing space as NBSP. Keep
    /// original bytes for transaction checks, and normalize only for planning.
    public func planningSuffix(_ raw: String) -> String {
        guard inWebArea || queryOnly, raw.last == "\u{00a0}" else { return raw }
        return String(raw.dropLast()) + " "
    }

    public static func read(_ span: TextSpan, limit: Int, plain: () -> String?,
                            attributed: () -> String?) -> String? {
        guard span.location >= 0, span.length > 0, span.length <= limit,
              span.location <= Int.max - span.length else { return nil }
        // A truncated range can signal a concurrent edit. Do not retry it.
        guard let value = plain() ?? attributed(), value.utf16.count == span.length else { return nil }
        return value
    }
}
