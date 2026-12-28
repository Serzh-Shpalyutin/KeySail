import Foundation

public enum AppFeature: String, Codable, CaseIterable, Hashable, Sendable {
    case layout, early, spelling, capitalization, substitution, manualLayout, caseChange, translation

    public var automatic: Bool {
        switch self {
        case .layout, .early, .spelling, .capitalization, .substitution: true
        default: false
        }
    }

    public static let automaticFeatures = Set(allCases.filter(\.automatic))
}

public enum EditorCompatibility: String, Codable, Sendable, CaseIterable {
    case automatic, standard, enhanced
}

public struct AppException: Codable, Equatable, Identifiable, Sendable {
    public let bundleID: String
    public let name: String
    public var disabled: Set<AppFeature>
    // nil also decodes existing exception records without resetting any switches.
    public var compatibility: EditorCompatibility?
    public var id: String { bundleID }

    public init?(bundleID: String, name: String, disabled: Set<AppFeature>, compatibility: EditorCompatibility? = nil) {
        let id = bundleID.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let display = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...240).contains(id.count), id.contains("."),
              id.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || ".-_".unicodeScalars.contains($0) }),
              !display.isEmpty, display.count <= 120 else { return nil }
        self.bundleID = id
        self.name = display
        self.disabled = disabled
        self.compatibility = compatibility
    }

    public static let defaults: [AppException] = [
        .init(bundleID: "com.apple.dt.Xcode", name: "Xcode", disabled: AppFeature.automaticFeatures),
        .init(bundleID: "com.microsoft.VSCode", name: "Visual Studio Code", disabled: AppFeature.automaticFeatures),
        .init(bundleID: "com.todesktop.230313mzl4w4u92", name: "Cursor", disabled: AppFeature.automaticFeatures)
    ].compactMap { $0 }
}

/// Bundle identifiers only, no application activity or text history.
public struct ApplicationPolicy: Sendable {
    private let exceptions: [String: AppException]
    public init(exceptions: [AppException] = []) {
        self.exceptions = Dictionary(exceptions.map { ($0.bundleID, $0) }, uniquingKeysWith: { first, _ in first })
    }

    public static func hardBlocked(_ bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        return id.isEmpty || ["1password", "bitwarden", "keepass", "keychain", "password", "authenticator",
                              "dashlane", "protonpass", "nordpass", "lastpass", "enpass", "com.agilebits",
                              "com.apple.terminal", "iterm", "warp", "alacritty", "kitty", "wezterm",
                              "ghostty", "hyper", "com.apple.loginwindow", "com.apple.systempreferences",
                              "com.apple.systemuiserver", "com.apple.securityagent", "local.keysail"]
            .contains(where: { id.contains($0) })
    }

    public func allows(_ feature: AppFeature, in bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        guard !Self.hardBlocked(id), !((exceptions[id]?.disabled ?? []).contains(feature)) else { return false }
        if feature == .early && (exceptions[id]?.disabled ?? []).contains(.layout) { return false }
        return true
    }

    public func permitsAny(in bundleID: String) -> Bool {
        AppFeature.allCases.contains { allows($0, in: bundleID) }
    }

    public func compatibility(in bundleID: String) -> EditorCompatibility {
        exceptions[bundleID.lowercased()]?.compatibility ?? .automatic
    }

    /// The browser's chrome and its web content have different trust boundaries.
    public static func isBrowser(_ bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        return ["safari", "chrome", "chromium", "firefox", "yandex", "opera", "brave",
                "microsoft.edgemac", "vivaldi", "browser", "thebrowser", "waterfox", "librewolf",
                "orion", "duckduckgo", "zen-browser"].contains(where: { id.contains($0) })
            || id.split(separator: ".").contains("arc")
    }

    // Test labels, DOM identifiers and autocomplete hints, never the field value.
    // Normalize hyphens and camelCase IDs such as oneTimeCode or cc-number.
    private static let protectedTerms = [
        "secure", "password", "passwd", "passphrase", "passcode", "pin code", "verification code",
        "security code", "pin input", "pin field", "pin entry", "pin number", "one time", "otp", "2fa",
        "mfa code", "auth code", "sms code", "login code", "confirmation code", "recovery code",
        "credit card", "debit card", "card number", "cardholder", "card expiry", "payment",
        "cc number", "cc name", "cc exp", "cc csc", "cc type", "cc given name", "cc family name",
        "cvv", "cvc", "iban", "bank account", "card no", "account number", "expiry date",
        "secret", "private key", "api key", "access token", "recovery phrase", "seed phrase",
        "парол", "пин код", "код подтверждения", "код из смс", "код доступа", "одноразов",
        "секрет", "код карты", "кредитн", "номер карт", "банковск", "срок действия", "код безопасности", "ключ доступа",
        "паспорт", "снилс", "address bar", "location bar", "omnibox", "url bar", "url field",
        "smart search", "search or enter", "search or type", "адресная строка", "введите адрес",
        "email", "e mail", "электронная почта", "username", "user name", "login", "логин",
        "телефон", "phone", "address line", "street address", "postal code", "date of birth", "bday",
        "social security", "passport", "дата рождения", "номер счета", "номер счёта",
        "terminal", "console", "command line", "командная строка"
    ].map { $0.replacingOccurrences(of: " ", with: "") }

    public static func sensitive(_ metadata: [String]) -> Bool {
        for value in metadata {
            let words = value.lowercased().split { !$0.isLetter && !$0.isNumber }
            if words.contains(where: { ["pin", "пин", "pwd", "tel", "ssn", "token", "2fa"].contains($0) }) {
                return true
            }
            let compact = words.joined()
            if protectedTerms.contains(where: { compact.contains($0) }) { return true }
        }
        return false
    }

    static func isSearch(_ subrole: String?, _ metadata: [String]) -> Bool {
        subrole == "AXSearchField" || metadata.contains { value in
            let label = value.lowercased()
            return ["search", "поиск", "найти", "искать", "query"].contains(where: { label.contains($0) })
        }
    }

    public static func safeField(bundleID: String, automatic: Bool, multiline: Bool,
                                 subrole: String?, metadata: [String], inWebArea: Bool = false,
                                 compatibility: EditorCompatibility = .automatic) -> Bool {
        guard !hardBlocked(bundleID), !sensitive([subrole ?? ""] + metadata) else { return false }
        let search = isSearch(subrole, metadata)
        if compatibility == .standard && search { return false }
        let browser = isBrowser(bundleID)
        if browser && !inWebArea && (search || !multiline) { return false }
        if (browser || inWebArea) && !multiline {
            guard inWebArea, compatibility != .standard else { return false }
            // Unlabelled web inputs could be identifiers, codes or other private fields.
            return search || metadata.contains { value in
                let label = value.lowercased()
                return ["message", "comment", "subject", "title", "reply", "caption", "description",
                        "chat", "compose", "post text", "feedback", "prompt", "write a", "type a message",
                        "сообщени", "комментар", "заголов", "названи", "тема", "ответ", "описани",
                        "запрос", "напишите", "отзыв", "текст публикации", "содержание", "topic",
                        "headline", "article", "post body", "question", "вопрос"].contains(where: { label.contains($0) })
            }
        }
        return true
    }
}
