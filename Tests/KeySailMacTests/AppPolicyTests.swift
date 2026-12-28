import Foundation
import Testing
import KeySailCore
@testable import KeySailMac

@MainActor
struct AppPolicyTests {
    @Test
    func perFeatureScopeAndSafety() throws {
        let rule = try #require(AppException(bundleID: "com.example.Editor", name: "Editor", disabled: [.layout, .substitution, .translation]))
        let defaultPolicy = ApplicationPolicy()
        #expect(defaultPolicy.allows(.spelling, in: "com.apple.TextEdit"))
        #expect(defaultPolicy.allows(.spelling, in: "com.example.Editor"))
        #expect(defaultPolicy.allows(.manualLayout, in: "com.example.Editor"))
        let policy = ApplicationPolicy(exceptions: [rule])
        #expect(!policy.allows(.layout, in: "com.example.Editor"))
        #expect(!policy.allows(.early, in: "com.example.editor"))
        #expect(!policy.allows(.substitution, in: "com.example.editor"))
        #expect(!policy.allows(.translation, in: "com.example.editor"))
        #expect(policy.allows(.spelling, in: "com.example.editor"))
        #expect(policy.allows(.caseChange, in: "com.example.editor"))
        #expect(policy.allows(.layout, in: "org.telegram.desktop"))
        for bundle in ["com.apple.Terminal", "com.1password.1password", "com.apple.Passwords", "com.apple.loginwindow", "com.mitchellh.ghostty", "local.keysail.development"] {
            #expect(!policy.permitsAny(in: bundle))
        }
        let all = try #require(AppException(bundleID: "com.example.editor", name: "Editor", disabled: Set(AppFeature.allCases)))
        #expect(!ApplicationPolicy(exceptions: [all]).permitsAny(in: all.id))
        #expect(ApplicationPolicy.safeField(bundleID: "com.apple.TextEdit", automatic: true, multiline: true, subrole: nil, metadata: ["text entry area"]))
        #expect(ApplicationPolicy.safeField(bundleID: "com.google.Chrome", automatic: true, multiline: true, subrole: nil, metadata: ["text area"]))
        #expect(!ApplicationPolicy.safeField(bundleID: "com.google.Chrome", automatic: true, multiline: false, subrole: nil, metadata: []))
        #expect(!ApplicationPolicy.safeField(bundleID: "com.apple.TextEdit", automatic: true, multiline: true, subrole: "AXSecureTextField", metadata: []))
        #expect(!ApplicationPolicy.safeField(bundleID: "com.example.Editor", automatic: false, multiline: false, subrole: nil, metadata: ["Password"]))
        #expect(!ApplicationPolicy.safeField(bundleID: "com.apple.Safari", automatic: false, multiline: false, subrole: nil, metadata: ["Address bar"]))
        #expect(!ApplicationPolicy.safeField(bundleID: "com.example.Editor", automatic: true, multiline: false, subrole: nil, metadata: ["Код подтверждения"]))
    }

    @Test
    func appRulesPersistIndependently() throws {
        let suite = "local.keysail.test.apps." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AppExceptionStore(defaults: defaults)
        #expect(store.entries.count == 3)
        defaults.set(false, forKey: "keysail.allCompatibleApps.v1")
        #expect(ApplicationPolicy(exceptions: store.entries).allows(.layout, in: "org.telegram.desktop"))
        #expect(!ApplicationPolicy(exceptions: store.entries).allows(.layout, in: "com.apple.dt.Xcode"))
        let id = try #require(store.add(bundleID: "com.example.Editor", name: "Editor"))
        #expect(store.entries.last?.disabled == Set(AppFeature.allCases))
        #expect(store.add(bundleID: "com.example.editor", name: "Duplicate") == id)
        #expect(store.entries.count == 4)
        #expect(store.add(bundleID: "com.apple.Terminal", name: "Terminal") == nil)
        store.setDisabled([.capitalization, .translation], for: id)
        store.setCompatibility(.enhanced, for: id)
        let reopened = AppExceptionStore(defaults: defaults)
        #expect(reopened.entries.last?.disabled == [.capitalization, .translation])
        let policy = ApplicationPolicy(exceptions: reopened.entries)
        #expect(policy.compatibility(in: "com.example.Editor") == .enhanced)
        #expect(!policy.allows(.translation, in: id))
        #expect(policy.compatibility(in: "com.apple.TextEdit") == .automatic)
        #expect(reopened.entries.last?.id == "com.example.editor")
        reopened.remove(id)
        #expect(AppExceptionStore(defaults: defaults).entries.count == 3)
    }

    @Test func oldExceptionsRemainDisabled() throws {
        let old = Data(#"[{"bundleID":"org.example.Mail","name":"Mail","disabled":["spelling","layout"]}]"#.utf8)
        let suite = "local.keysail.test.compatibility." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(old, forKey: "keysail.appExceptions.v1")
        let store = AppExceptionStore(defaults: defaults)
        let policy = ApplicationPolicy(exceptions: store.entries)
        #expect(policy.compatibility(in: "org.example.mail") == .automatic)
        #expect(!policy.allows(.spelling, in: "org.example.mail"))
        #expect(!policy.allows(.early, in: "org.example.mail"))
    }
}
