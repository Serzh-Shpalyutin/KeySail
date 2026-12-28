import ApplicationServices
import Foundation
import Testing
import KeySailCore
@testable import KeySailMac

@MainActor
struct BrowserEditorTests {
    @Test func detachedFinderRenameRequiresRealFocusAndAllSetters() {
        let field: [String: Any] = [kAXRoleAttribute: kAXTextFieldRole,
                                     kAXEnabledAttribute: true, kAXIsEditableAttribute: true]
        func allowed(_ values: [String: Any], bundle: String = "com.apple.finder", owner: Bool = true,
                     focused: Bool = true, range: Bool = true, replace: Bool = true, value: Bool = true) -> Bool {
            AccessibleEditor.detachedFinderField(values, bundleID: bundle, ownerConfirmed: owner, focused: focused,
                                                  canSelect: range, canReplace: replace, canSetValue: value)
        }
        #expect(allowed(field))
        #expect(!allowed(field, owner: false))
        #expect(!allowed(field, focused: false))
        #expect(!allowed(field, range: false))
        #expect(!allowed(field, replace: false))
        #expect(!allowed(field, value: false))
        #expect(!allowed(field, bundle: "com.apple.finder.fake"))
        for (key, value) in [(kAXSubroleAttribute, kAXSecureTextFieldSubrole as Any),
                             ("AXIsPassword", true), (kAXTitleAttribute, "Пароль"),
                             ("AXDOMIdentifier", "html-name"), (kAXRoleAttribute, "AXList"),
                             (kAXIsEditableAttribute, false)] {
            var bad = field; bad[key] = value
            #expect(!allowed(bad))
        }
    }

    @Test func protectedMetadataOverridesSearchLabel() {
        let search: [String: Any] = [kAXRoleAttribute: kAXTextFieldRole,
                                     kAXSubroleAttribute: "AXSearchField", kAXDescriptionAttribute: "Поиск"]
        #expect(AccessibleEditor.unprotected(search))
        let vetoes: [(String, Any)] = [
            (kAXSubroleAttribute, kAXSecureTextFieldSubrole), (kAXIsEditableAttribute, false),
            (kAXEnabledAttribute, false), ("AXIsPassword", true), ("AXIsSecure", true),
            ("AXProtectedContent", true), ("AXReadOnly", true),
            ("AXAutocompleteValue", "one-time-code"), ("AXAutocompleteValue", "cc-number"),
            ("AXDOMIdentifier", "userPassword"), ("AXDOMClassList", ["search", "payment-card"]),
            ("AXInputType", "password"), (kAXHelpAttribute, "Код подтверждения"),
            (kAXTitleAttribute, "Пароль"), (kAXPlaceholderValueAttribute, "Введите номер карты")
        ]
        for (attribute, value) in vetoes {
            var field = search
            field[attribute] = value
            #expect(!AccessibleEditor.unprotected(field))
        }
    }

    @Test func nativeAdvertisedMetadataSkipsUnknownButRetainsEveryProtectionFlag() {
        let app = "ru.keepcoder.Telegram"
        let offered: Set<String> = [kAXRoleAttribute, kAXSubroleAttribute,
            kAXDescriptionAttribute, kAXEnabledAttribute, "AXIsSecure", "AXIsPassword",
            kAXValueAttribute, kAXSelectedTextAttribute, kAXChildrenAttribute]
        var reads: [String] = []
        let normal = AccessibleEditor.readAdvertisedMetadata(offered) { key in
            reads.append(key)
            switch key {
            case kAXRoleAttribute: return (.success, kAXTextAreaRole)
            case kAXSubroleAttribute: return (.noValue, nil)
            case kAXDescriptionAttribute: return (.success, "Message")
            case kAXEnabledAttribute: return (.success, true)
            case "AXIsSecure", "AXIsPassword": return (.success, false)
            default: Issue.record("Unexpected metadata request"); return (.failure, nil)
            }
        }
        #expect(normal.values != nil)
        #expect(AccessibleEditor.unprotected(normal.values ?? [:], bundleID: app))
        #expect(Set(reads) == offered.subtracting([kAXValueAttribute, kAXSelectedTextAttribute, kAXChildrenAttribute]))
        for security in ["AXIsSecure", "AXIsPassword"] {
            let blocked = AccessibleEditor.readAdvertisedMetadata(offered) { key in
                if key == security { return (.success, true) }
                if key == kAXRoleAttribute { return (.success, kAXTextAreaRole) }
                return (.noValue, nil)
            }
            #expect(blocked.values != nil)
            #expect(!AccessibleEditor.unprotected(blocked.values ?? [:], bundleID: app))
            let failed = AccessibleEditor.readAdvertisedMetadata(offered) { key in
                if key == security { return (.cannotComplete, nil) }
                if key == kAXRoleAttribute { return (.success, kAXTextAreaRole) }
                return (.noValue, nil)
            }
            #expect(failed.values == nil)
        }
        let wrongRole = AccessibleEditor.readAdvertisedMetadata([kAXRoleAttribute]) { _ in
            (.success, kAXSecureTextFieldSubrole)
        }
        #expect(wrongRole.values == nil)
    }

    @Test func telegramMissingOptionalIdentifierDoesNotSuppressSecurityChecks() {
        let offered: Set<String> = [kAXRoleAttribute, kAXSubroleAttribute,
            kAXIdentifierAttribute, kAXEnabledAttribute, "AXIsSecure", "AXIsPassword"]
        func metadata(identifier: AXError, secure: Bool, id: String? = nil,
                      securityFailure: Bool = false) -> [String: Any]? {
            AccessibleEditor.readAdvertisedMetadata(offered) { key in
                switch key {
                case kAXRoleAttribute: return (.success, kAXTextAreaRole)
                case kAXIdentifierAttribute: return (identifier, id)
                case kAXSubroleAttribute: return (.noValue, nil)
                case kAXEnabledAttribute: return (.success, true)
                case "AXIsSecure": return securityFailure ? (.failure, nil) : (.success, secure)
                case "AXIsPassword": return (.success, false)
                default: return (.failure, nil)
                }
            }.values
        }
        let admitted = metadata(identifier: .failure, secure: false)
        #expect(admitted != nil && AccessibleEditor.unprotected(admitted ?? [:]))
        let secured = metadata(identifier: .failure, secure: true)
        #expect(secured != nil && !AccessibleEditor.unprotected(secured ?? [:]))
        let sensitiveID = metadata(identifier: .success, secure: false, id: "password")
        #expect(sensitiveID != nil && !AccessibleEditor.unprotected(sensitiveID ?? [:]))
        #expect(metadata(identifier: .cannotComplete, secure: false) == nil)
        #expect(metadata(identifier: .failure, secure: false, securityFailure: true) == nil)
    }

    @Test func telegramUnsetNativeLabelsStillRequireValidRoleAndProtectionFlags() {
        let optional: Set<String> = [kAXIdentifierAttribute, kAXPlaceholderValueAttribute,
            kAXTitleAttribute, kAXDescriptionAttribute, kAXRoleDescriptionAttribute, kAXHelpAttribute]
        let security: Set<String> = [kAXSubroleAttribute, kAXEnabledAttribute, kAXIsEditableAttribute,
            "AXReadOnly", "AXIsSecure", "AXIsPassword", "AXProtectedContent", "AXDOMIdentifier",
            "AXDOMClassList", "AXAutocompleteValue", "AXInputType"]
        let offered = optional.union(security).union([kAXRoleAttribute])
        func result(failing: String? = nil, protectedLabel: String? = nil) -> [String: Any]? {
            AccessibleEditor.readAdvertisedMetadata(offered) { key in
                if key == kAXRoleAttribute { return (.success, kAXTextAreaRole) }
                if key == failing { return (.failure, nil) }
                if key == protectedLabel { return (.success, "Пароль") }
                if optional.contains(key) { return (.failure, nil) }
                if key == kAXEnabledAttribute || key == kAXIsEditableAttribute { return (.success, true) }
                if ["AXReadOnly", "AXIsSecure", "AXIsPassword", "AXProtectedContent"].contains(key) {
                    return (.success, false)
                }
                return (.noValue, nil)
            }.values
        }
        let admitted = result()
        #expect(admitted != nil && AccessibleEditor.unprotected(admitted ?? [:]))
        for attribute in security { #expect(result(failing: attribute) == nil) }
        for label in optional {
            let protected = result(protectedLabel: label)
            #expect(protected != nil && !AccessibleEditor.unprotected(protected ?? [:]))
        }
    }

    @Test func metadataRecoveryAdmitsVerifiedNativeTextAreaButKeepsWebAndProtectedFieldsStrict() {
        let offered: Set<String> = [kAXRoleAttribute, kAXSubroleAttribute, kAXIdentifierAttribute,
            kAXEnabledAttribute, "AXIsSecure", "AXDOMIdentifier", kAXValueAttribute, kAXSelectedTextAttribute]
        func recovered(surface: AccessibleEditor.Container, bundle: String, role: String = kAXTextAreaRole,
                       identifierError: AXError = .failure, protected: Bool = false, protectionError: AXError = .success) -> [String: Any]? {
            AccessibleEditor.recoverMetadata(role: role, surface: surface, bundleID: bundle) { expected, relaxed in
                AccessibleEditor.readAdvertisedMetadata(offered, expectedRole: expected, allowMissingLabels: relaxed) { key in
                    switch key {
                    case kAXRoleAttribute: return (.success, role)
                    case kAXIdentifierAttribute: return (identifierError, nil)
                    case kAXSubroleAttribute, "AXDOMIdentifier": return (.noValue, nil)
                    case kAXEnabledAttribute: return (.success, true)
                    case "AXIsSecure": return (protectionError, protected)
                    default: Issue.record("Metadata recovery must never read text"); return (.failure, nil)
                    }
                }
            }.values
        }
        let textEdit = recovered(surface: .native, bundle: "com.apple.textedit")
        #expect(textEdit != nil && AccessibleEditor.unprotected(textEdit ?? [:]))
        #expect(recovered(surface: .native, bundle: "com.apple.textedit", protectionError: .failure) == nil)
        let secure = recovered(surface: .native, bundle: "com.apple.textedit", protected: true)
        #expect(secure != nil && !AccessibleEditor.unprotected(secure ?? [:]))
        #expect(recovered(surface: .native, bundle: "com.apple.textedit", role: kAXTextFieldRole) == nil)
        #expect(recovered(surface: .native, bundle: "example.unknown-editor") == nil)
        #expect(recovered(surface: .unknown, bundle: "com.apple.textedit") == nil)
        #expect(recovered(surface: .protected, bundle: "com.apple.textedit") == nil)
        for (bundle, surface) in [("com.openai.codex", AccessibleEditor.Container.web), ("com.google.chrome", .web), ("com.openai.codex", .native)] {
            #expect(recovered(surface: surface, bundle: bundle) == nil)
            let normal = recovered(surface: surface, bundle: bundle, identifierError: .noValue)
            #expect(normal != nil && AccessibleEditor.unprotected(normal ?? [:]))
        }
    }

    @Test func exactNativeToolbarMetadataAndSecurityVeto() {
        let app = "ru.yandex.desktop.yandex-browser"
        let native: [String: Any] = [kAXRoleAttribute: kAXTextFieldRole,
            kAXDescriptionAttribute: "Адресная строка", "AXDOMIdentifier": "omnibox",
            "AXDOMClassList": ["omnibox"], kAXEnabledAttribute: true]
        #expect(AccessibleEditor.unprotected(native, bundleID: app, native: true, nativeToolbar: true))
        #expect(!AccessibleEditor.unprotected(native, bundleID: app, native: false))
        for (key, value) in [("AXIsPassword", true as Any), ("AXAutocompleteValue", "one-time-code"),
                             ("AXDOMClassList", ["omnibox", "password"]), (kAXHelpAttribute, "Номер карты")] {
            var protected = native
            protected[key] = value
            #expect(!AccessibleEditor.unprotected(protected, bundleID: app, native: true, nativeToolbar: true))
        }
    }

    @Test func yandexSearchBeforeAndAfterSpace() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let planner = AutomaticEditPlanner(model: try FrequencyLanguageModel(
            contentsOf: root.appendingPathComponent("Data/LanguageModel/LanguageModel.json")))
        let lexicon = UserLexicon(base: SystemLexicon(), vocabulary: UserVocabulary())
        let app = "ru.yandex.desktop.yandex-browser"
        let label = "Адресная строка и\u{a0}строка поиска"
        #expect(AccessibleEditor.unprotected([kAXDescriptionAttribute: label], bundleID: app, native: true))
        #expect(!AccessibleEditor.unprotected([kAXDescriptionAttribute: label, "AXIsSecure": true],
                                               bundleID: app, native: true))
        for web in [true, false] {
            let access = try #require(EditorAccess(bundleID: app, automatic: true, compatibility: .automatic,
                role: "AXTextField", subrole: nil, metadata: [web ? "Поиск" : label], inWebArea: web,
                editable: true, canSelect: true, canReplace: false, native: !web, canSetValue: true))
            #expect(access.canWriteQuery)
            for tail in ["", " ", "\u{a0}"] {
                var document = "туув" + tail
                let caret = TextSpan(location: document.utf16.count, length: 0)
                let input = access.planningSuffix(document)
                let planned = tail.isEmpty
                    ? planner.partialWord(input, start: 0, cursor: caret.location, source: .russian, lexicon: lexicon)
                    : planner.completedWord(input, start: 0, cursor: caret.location, source: .russian, lexicon: lexicon)
                let edit = try #require(planned)
                let result = SearchTransaction.run(original: edit.original, replacement: edit.replacement, caret: caret,
                    focused: { true }, count: { document.utf16.count }, selection: { caret },
                    text: { _ in document }, write: { document = $0 },
                    collapse: { _ in Issue.record("Unexpected selection change") }, settle: { _ in true })
                #expect(result == .applied)
                #expect(document == "need" + tail)
            }
        }
    }

    @Test func screenshotWordLayoutAndSpellingEvidence() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let model = try FrequencyLanguageModel(contentsOf: root.appendingPathComponent("Data/LanguageModel/LanguageModel.json"))
        let planner = AutomaticEditPlanner(model: model)
        let lexicon = UserLexicon(base: SystemLexicon(), vocabulary: UserVocabulary())
        for original in ["l;tynkmvtys", "l;tyntkmvtys"] {
            let suffix = original + " "
            let converted = LayoutConverter().convert(original, from: .english) ?? ""
            let edit = planner.completedWord(suffix, start: 0, cursor: suffix.utf16.count, source: .english, lexicon: lexicon)
            #expect(SearchTransaction.accepts(suffix))
            #expect(edit?.replacement == converted)
            if original == "l;tynkmvtys" { #expect(converted == "джентльмены") }
        }
    }

    /// The actual layout model, a synthetic page, and a simulated delayed editor.
    /// No desktop events or browser automation.
    @Test func layoutWithPageSearchAndDelayedInsertion() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let planner = AutomaticEditPlanner(model: try FrequencyLanguageModel(
            contentsOf: root.appendingPathComponent("Data/LanguageModel/LanguageModel.json")))
        let lexicon = UserLexicon(base: SystemLexicon(), vocabulary: UserVocabulary())
        for (app, role, label, web) in [
            ("com.apple.Safari", "AXTextField", "WEB_BROWSER_ADDRESS_AND_SEARCH_FIELD", false),
            ("ru.yandex.desktop.yandex-browser", "AXTextArea", "Введите запрос или адрес", true),
            ("com.google.Chrome", "AXComboBox", "search_query", true),
            ("org.chromium.Chromium", "AXTextField", "Address and search bar", false)
        ] {
            let access = try #require(EditorAccess(bundleID: app, automatic: true,
                compatibility: .automatic, role: role, subrole: nil, metadata: [label],
                inWebArea: web, editable: true, canSelect: false, canReplace: false,
                native: !web, canSetValue: true, leaf: true))
            #expect(access.canWriteQuery && access.remote)
            for (input, expected, source) in [
                ("туув", "need", InputLanguage.russian), ("ащк", "for", .russian),
                ("Ghbdtn", "Привет", .english), ("l;tynkmvtys", "джентльмены", .english),
                ("l;tyntkmvtys", "джентельмены", .english)
            ] {
                var document = input + "\u{00a0}"
                let caret = TextSpan(location: document.utf16.count, length: 0)
                let edit = try #require(planner.completedWord(access.planningSuffix(document), start: 0,
                    cursor: caret.location, source: source, lexicon: lexicon))
                #expect(edit.replacement == expected)
                var pending: String?
                var writes = 0
                let result = SearchTransaction.run(original: edit.original, replacement: edit.replacement,
                    caret: caret, editSpan: edit.span, focused: { true }, count: { document.utf16.count },
                    selection: { caret }, text: { _ in document },
                    write: { writes += 1; pending = $0 },
                    collapse: { _ in Issue.record("Unexpected caret change") },
                    settle: { _ in
                        if let target = pending { document = target; pending = nil }
                        return access.delayed
                    })
                #expect(result == .applied)
                #expect(writes == 1)
                #expect(document == expected + "\u{00a0}")
                #expect(planner.completedWord(access.planningSuffix(input + " "), start: 0,
                    cursor: caret.location, source: source, lexicon: lexicon,
                    exclusions: [input.lowercased()]) == nil)
            }
        }
    }
}
