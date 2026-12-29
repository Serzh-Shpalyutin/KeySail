import AppKit
import ApplicationServices
import Testing
import WebKit
import Carbon
import KeySailCore
@testable import KeySailMac

@MainActor
final class LocalEditor: EditorEnvironment {
    enum Behavior { case accepts, ignores, refuses, races, losesFocus, lateSelection, keyAfterRefusal, lostCaret, revoke }
    var behavior = Behavior.accepts
    var trusted = true
    var revokedAccesses = 0
    var secure = false
    var language: InputLanguage? = .russian
    var front: (pid: pid_t, bundle: String)? = (700001, "com.google.chrome")
    var identity: pid_t = 700010
    var field = AXUIElementCreateApplication(700001)
    var view = NSTextView(frame: .init(x: 0, y: 0, width: 400, height: 100))
    var writes = 0, reads = 0, switches = 0, selections = 0
    var leaf = false
    var isSearch = false
    var nativeField = false
    var textOnlySearchArea = false
    var resetCaretAfterValue = false
    var keyboardEditingAvailable = false
    var keyboardWrites = 0
    func keyboardSelectSuffix(_ length: Int, pid: pid_t) -> Bool {
        guard front?.pid == pid, length <= view.selectedRange().location else { return false }
        view.setSelectedRange(NSRange(location: view.selectedRange().location - length, length: length))
        return true
    }
    func keyboardReplaceSelection(_ text: String, pid: pid_t) -> Bool {
        guard front?.pid == pid, view.selectedRange().length > 0 else { return false }
        keyboardWrites += 1; append(text); return true
    }
    func keyboardCollapseRight(pid: pid_t) -> Bool {
        guard front?.pid == pid else { return false }
        view.setSelectedRange(NSRange(location: NSMaxRange(view.selectedRange()), length: 0)); return true
    }
    var transient = false
    var web: Bool { front?.bundle == "com.google.chrome" }
    func open(_ input: String, native: Bool = false, leaf: Bool = false) {
        front = native ? (700002, "com.apple.textedit") : (700001, "com.google.chrome")
        // Opaque identity only. No AX IPC in this adapter.
        identity += 1
        field = AXUIElementCreateApplication(identity)
        view = NSTextView(frame: .init(x: 0, y: 0, width: 400, height: 100))
        self.leaf = leaf
        append(input)
    }
    func append(_ text: String) {
        view.insertText(text, replacementRange: view.selectedRange())
    }
    func select(_ target: InputLanguage) -> InputSourceController.Change? {
        switches += 1
        language = target
        return nil
    }
    func restore(_ change: InputSourceController.Change) { Issue.record("Unexpected OS switch") }
    func focused(_ pid: pid_t, timeout: Float) -> AXUIElement? { front?.pid == pid ? field : nil }
    func access(_ field: AXUIElement, bundleID: String, automatic: Bool,
                compatibility: EditorCompatibility) -> EditorAccess? {
        guard CFEqual(field, self.field) else { return nil }
        return EditorAccess(bundleID: bundleID, automatic: automatic, compatibility: compatibility,
            role: nativeField ? "AXTextField" : "AXTextArea", subrole: nil,
            metadata: [isSearch ? "Search query" : "Message"], inWebArea: web && !nativeField,
            editable: true, canSelect: true, canReplace: true, native: nativeField, canSetValue: true,
            leaf: leaf, nativeToolbar: nativeField && isSearch && EditorAccess.nativeBrowser(bundleID),
            textOnlySearchArea: textOnlySearchArea)
    }
    func attribute(_ name: String, on field: AXUIElement) -> CFTypeRef? {
        guard CFEqual(field, self.field) else { return nil }
        let r = view.selectedRange()
        switch name {
        case kAXSelectedTextRangeAttribute:
            var range = CFRange(location: r.location, length: r.length)
            return AXValueCreate(.cfRange, &range)
        case kAXNumberOfCharactersAttribute: return NSNumber(value: view.string.utf16.count)
        case kAXSelectedTextAttribute:
            if transient { transient = false; return nil }
            return (view.string as NSString).substring(with: r) as CFString
        default: return nil
        }
    }
    private func decode(_ value: AXValue) -> NSRange? {
        var r = CFRange()
        guard AXValueGetValue(value, .cfRange, &r), r.location >= 0, r.length >= 0,
              NSMaxRange(NSRange(location: r.location, length: r.length)) <= view.string.utf16.count else { return nil }
        return NSRange(location: r.location, length: r.length)
    }
    func read(_ name: String, on field: AXUIElement, range: AXValue, result: inout CFTypeRef?) -> AXError {
        if !trusted { revokedAccesses += 1 }
        reads += 1
        guard CFEqual(field, self.field), let r = decode(range) else { return .failure }
        result = (view.string as NSString).substring(with: r) as CFString
        return .success
    }
    func write(_ name: String, on field: AXUIElement, value: CFTypeRef) -> AXError {
        if !trusted { revokedAccesses += 1 }
        guard CFEqual(field, self.field), !secure else { Issue.record("Unsafe write"); return .failure }
        if name == kAXSelectedTextRangeAttribute {
            guard let r = decode(value as! AXValue) else { return .failure }
            view.setSelectedRange(r)
            if r.length > 0 {
                selections += 1
                if behavior == .revoke { trusted = false }
                if behavior == .lateSelection { transient = true }
                if behavior == .losesFocus { open("safe ", native: true) }
            }
            return .success
        }
        writes += 1
        if behavior == .refuses || behavior == .keyAfterRefusal { return .attributeUnsupported }
        if behavior == .ignores { return .success }
        if name == kAXValueAttribute {
            #expect(((leaf || (isSearch && textOnlySearchArea)) && web) || (nativeField && isSearch))
            view.setSelectedRange(NSRange(location: 0, length: view.string.utf16.count))
        } else { #expect(name == kAXSelectedTextAttribute && view.selectedRange().length > 0) }
        append(value as! String)
        if behavior == .lostCaret { view.setSelectedRange(NSRange(location: 0, length: 0)) }
        if name == kAXValueAttribute && resetCaretAfterValue {
            view.setSelectedRange(NSRange(location: 0, length: 0))
        }
        return .success
    }
    func quiet(since start: TimeInterval) -> Bool {
        (behavior != .races && !(behavior == .keyAfterRefusal && writes > 0)) || view.selectedRange().length == 0
    }
    func pointerQuiet(since start: TimeInterval) -> Bool { true }
}

@MainActor
struct BoundaryRecoveryTests {
    private static let model: FrequencyLanguageModel? = {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try? FrequencyLanguageModel(contentsOf: root.appendingPathComponent("Data/LanguageModel/LanguageModel.json"))
    }()
    private func requireModel() throws -> FrequencyLanguageModel {
        try #require(Self.model)
    }
    private func controller(_ e: LocalEditor) throws -> ManualCorrectionController {
        ManualCorrectionController(editor: e, model: try requireModel(), features: AppFeature.automaticFeatures)
    }
    private func space(_ c: ManualCorrectionController) {
        // Use the real passive event classifier. No tap registration or post.
        for down in [true, false] {
            guard let cg = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Space), keyDown: down)
                else { Issue.record("Missing Space event"); return }
            cg.flags = []
            guard let event = NSEvent(cgEvent: cg), let boundary = WordBoundaryMonitor.classify(event)
                else { Issue.record("Missing boundary"); return }
            c.handleBoundary(boundary)
        }
    }

    @Test func timedPauseStopsInputAndRestoresExactSelection() throws {
        let e = LocalEditor()
        var sounds = 0
        let c = ManualCorrectionController(editor: e, model: try requireModel(),
            features: [.manualLayout, .layout, .early, .capitalization], onSuccessfulEdit: { sounds += 1 })
        c.pauseFunctions(for: .thirtyMinutes)
        #expect(c.isPaused && !c.enabled && !c.automaticEnabled && !c.earlyEnabled)
        #expect(c.featureSelected(.layout) && c.featureSelected(.capitalization) && !c.featureSelected(.spelling))
        c.setSpellingEnabled(true)
        c.setEnabled(true)
        #expect(!c.spellingEnabled && !c.enabled)
        e.open("туув ")
        space(c)
        #expect(e.view.string == "туув " && e.reads == 0 && e.writes == 0 && sounds == 0)
        c.pauseFunctions(for: .twoHours)
        #expect(c.featureSelected(.layout) && !c.featureSelected(.spelling))
        c.resumeFunctions()
        #expect(!c.isPaused && c.enabled && c.automaticEnabled && c.earlyEnabled && c.capitalizationEnabled && !c.spellingEnabled)
        space(c)
        #expect(e.view.string == "Need " && e.writes == 1 && sounds == 1)
    }

    @Test func automaticTimerResumesWithoutUserAction() async throws {
        let e = LocalEditor()
        let c = try controller(e)
        c.pauseFunctions(until: Date().addingTimeInterval(0.15))
        #expect(c.isPaused && !c.enabled)
        // Other MainActor fixtures may run before the timer task gets a turn.
        for _ in 0..<20 {
            if !c.isPaused { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(!c.isPaused && c.enabled && c.automaticEnabled)
    }

    @Test func monitorIgnoresOwnRepeatedAndModifiedSpacesThenAcceptsFreshInput() throws {
        let e = LocalEditor()
        let c = try controller(e)
        e.open("Ghbdtn ", native: true)
        e.language = .english
        for kind in 0...2 {
            let cg = try #require(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Space), keyDown: true))
            cg.flags = kind == 0 ? .maskCommand : []
            if kind == 1 { cg.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
            if kind == 2 { cg.setIntegerValueField(.eventSourceUserData, value: WordBoundaryMonitor.ownEvent) }
            let event = try #require(NSEvent(cgEvent: cg))
            if let boundary = WordBoundaryMonitor.classify(event) { c.handleBoundary(boundary) }
        }
        #expect(e.writes == 0 && c.boundariesReceived == 0)
        space(c)
        #expect(e.writes == 1 && c.boundariesReceived == 1 && c.confirmedEdits == 1)
        #expect(e.view.string == "Привет ")
    }

    @Test func physicalSpaceConsumesSearchCompletionBeforeRepair() throws {
        let e = LocalEditor()
        let c = try controller(e)
        e.open("туувsuggestion", leaf: true)
        e.isSearch = true
        e.view.setSelectedRange(NSRange(location: 4, length: 10))
        c.handleBoundary(.began)
        #expect(e.writes == 0 && e.view.string == "туувsuggestion")
        e.append(" ")
        c.handleBoundary(.ended)
        #expect(e.view.string == "need " && e.writes == 1 && c.confirmedEdits == 1)
        #expect(e.view.selectedRange() == NSRange(location: 5, length: 0))
    }

    @Test func centralSearchWithRenderedTextChildGetsOneValueWrite() throws {
        let e = LocalEditor()
        let c = try controller(e)
        e.open("туув ")
        e.isSearch = true
        e.textOnlySearchArea = true
        space(c)
        #expect(e.view.string == "need " && e.writes == 1 && c.confirmedEdits == 1)
        #expect(e.selections == 0 && e.keyboardWrites == 0)
        #expect(e.view.selectedRange() == NSRange(location: 5, length: 0))
        e.open("https://туув ")
        space(c)
        #expect(e.view.string == "https://туув " && e.writes == 1)
    }

    @Test func successSoundOnlyForConfirmedCorrectionsAndHonorsMute() throws {
        let e = LocalEditor()
        var sounds = 0
        let c = ManualCorrectionController(editor: e, model: try requireModel(),
            features: AppFeature.automaticFeatures, onSuccessfulEdit: { sounds += 1 })
        e.open("туув ")
        e.behavior = .refuses
        space(c)
        #expect(sounds == 0 && c.confirmedEdits == 0)
        e.behavior = .accepts
        e.open("туув ")
        space(c)
        #expect(sounds == 1 && c.confirmedEdits == 1)
        e.open("туув ")
        e.language = .russian
        c.setSoundEnabled(false)
        space(c)
        #expect(sounds == 1 && c.confirmedEdits == 2)
        c.setSoundEnabled(true)
        e.open("туув ")
        e.language = .russian
        space(c)
        #expect(sounds == 2 && c.confirmedEdits == 3)
    }

    @Test func centralSearchValueResetKeepsCaretAfterReplacementAndSpace() throws {
        let e = LocalEditor()
        let c = try controller(e)
        e.open("ghbdtn ")
        e.language = .english
        e.isSearch = true
        e.textOnlySearchArea = true
        e.resetCaretAfterValue = true
        space(c)
        #expect(e.view.string == "привет " && e.writes == 1 && c.confirmedEdits == 1)
        #expect(e.view.selectedRange() == NSRange(location: 7, length: 0))
        #expect(e.selections == 0 && e.keyboardWrites == 0 && e.language == .russian)
        e.append("мир")
        #expect(e.view.string == "привет мир")
    }

    @Test func keyboardRouteWorksEvenWhenRemoteAXSetterRefuses() throws {
        let e = LocalEditor()
        let c = try controller(e)
        e.open("туув ")
        e.behavior = .refuses
        e.keyboardEditingAvailable = true
        space(c)
        #expect(e.view.string == "Need ")
        #expect(e.keyboardWrites == 1 && e.writes == 0 && c.confirmedEdits == 1)
        #expect(e.view.selectedRange() == NSRange(location: 5, length: 0))
    }

    @Test func keyboardRouteCorrectsLeadingRussianPhysicalKeyInCodex() throws {
        let e = LocalEditor()
        let c = try controller(e)
        e.open("[jnz ")
        e.front = (700001, "com.openai.codex")
        e.language = .english
        e.behavior = .refuses
        e.keyboardEditingAvailable = true
        space(c)
        #expect(e.view.string == "Хотя ")
        #expect(e.keyboardWrites == 1 && e.writes == 0 && c.confirmedEdits == 1)
        #expect(e.view.selectedRange() == NSRange(location: 5, length: 0))
    }

    @Test func refusedThenSameFieldPlainAndNative() throws {
        for failure in [LocalEditor.Behavior.ignores, .refuses] {
            let e = LocalEditor()
            let c = try controller(e)
            e.open("туув ")
            e.behavior = failure
            space(c)
            #expect(e.writes == 1 && e.switches == 0 && e.view.string == "туув ")
            #expect(e.view.selectedRange() == NSRange(location: 5, length: 0))
            #expect(c.boundariesReceived == 1 && c.confirmedEdits == 0)
            #expect(c.lastIssue.contains(failure == .ignores ? "текст не изменился" : "ошибку AX"))
            e.behavior = .accepts
            c.handleBoundary(.letterBegan)
            e.append("ащк ")
            space(c)
            #expect(e.view.string == "need for ")
            #expect(c.confirmedEdits == 1 && e.writes == 2 && e.switches == 1)
            e.open("need for ызуув ", leaf: true)
            e.language = .russian
            space(c)
            #expect(e.view.string == "need for speed ")
            #expect(c.boundariesReceived == 3 && c.confirmedEdits == 2)
            e.open("туув ")
            e.language = .russian
            e.behavior = failure
            space(c)
            #expect(c.confirmedEdits == 2 && e.writes == 4)
            c.resetInputContext()
            e.open("Ghbdtn ", native: true)
            e.language = .english
            e.behavior = .accepts
            space(c)
            #expect(e.view.string == "Привет ")
            #expect(e.view.selectedRange() == NSRange(location: 7, length: 0))
            #expect(c.confirmedEdits == 3 && c.boundariesReceived == 5 && e.writes == 5)
            #expect(c.lastIssue.isEmpty && c.enabled && c.automaticEnabled && c.earlyEnabled)
            #expect(c.capitalizationEnabled && c.spellingEnabled && c.substitutionEnabled)
        }
    }

    @Test func freshInputAfterAbortedOrLostFocus() throws {
        for failure in [LocalEditor.Behavior.races, .losesFocus] {
            let e = LocalEditor()
            let c = try controller(e)
            e.open("туув ")
            e.behavior = failure
            space(c)
            #expect(e.writes == 0 && e.switches == 0 && c.confirmedEdits == 0)
            #expect(!c.lastIssue.contains("ошибку AX"))
            if failure == .losesFocus { #expect(e.view.string == "safe ") }
            else {
                #expect(e.view.selectedRange() == NSRange(location: 5, length: 0))
                #expect(c.lastIssue.contains("до вызова AX"))
                e.append("а")
                #expect(e.view.string == "туув а")
            }
            e.behavior = .accepts
            e.open("привет ", native: true)
            space(c)
            #expect(e.view.string == "Привет " && e.writes == 1)
            c.undo()
            #expect(e.view.string == "привет " && e.writes == 2)
        }
    }

    @Test func delayedSpaceCannotOutliveActivationOrInput() async throws {
        let e = LocalEditor()
        let c = try controller(e)
        e.open("туув")
        space(c)
        c.handleBoundary(.letterBegan)
        e.append(" а")
        c.resetInputContext()
        e.open("Ghbdtn ", native: true)
        e.language = .english
        space(c)
        try await Task.sleep(for: .milliseconds(130))
        #expect(e.view.string == "Привет " && e.writes == 1 && c.confirmedEdits == 1)
        #expect(c.boundariesReceived == 2)
    }

    @Test func keyArrivesWhileAXHasRejectedButSelectionRemains() throws {
        let e = LocalEditor()
        let c = try controller(e)
        e.open("туув ")
        e.behavior = .keyAfterRefusal
        space(c)
        #expect(e.writes == 1 && e.switches == 0 && c.confirmedEdits == 0)
        #expect(e.view.selectedRange() == NSRange(location: 5, length: 0))
        c.handleBoundary(.letterBegan)
        e.append("а")
        #expect(e.view.string == "туув а")
    }

    @Test func noReadInSecureOrExcludedApp() throws {
        let e = LocalEditor()
        let c = try controller(e)
        e.open("туув ")
        e.secure = true
        space(c)
        e.secure = false
        e.front = (700003, "com.apple.terminal")
        space(c)
        #expect(e.reads == 0 && e.writes == 0 && c.boundariesReceived == 0)
    }

    @Test func lateSelectedTextInRichField() throws {
        let e = LocalEditor()
        let c = try controller(e)
        e.open("Ghbdtn\u{a0}")
        e.language = .english
        e.behavior = .lateSelection
        space(c)
        #expect(e.view.string == "Привет\u{a0}" && e.writes == 1 && c.confirmedEdits == 1)
    }

    @Test func rapidPhraseFromOneFinalBoundary() throws {
        for (input, expected) in [
            ("туув ащк ызуув ", "need for speed "),
            ("Туув ащк ызуув ", "Need for speed "),
            ("туув\u{a0}ащк ызуув\u{a0}", "need\u{a0}for speed\u{a0}"),
            ("туув ащк\u{a0}ызуув ", "need for\u{a0}speed ")
        ] {
            let e = LocalEditor()
            let c = try controller(e)
            e.open(input)
            space(c)
            #expect(e.view.string == expected)
            #expect(e.writes == 1 && e.switches == 1 && c.confirmedEdits == 1)
        }
    }
    @Test func tripleDoesNotCrossUndoExclusionOrMixedProse() throws {
        let planner = AutomaticEditPlanner(model: try requireModel())
        for (text, excluded, undo) in [
            ("туув ащк ызуув ", Set(["туув"]), nil as TextSpan?),
            ("туув ащк ызуув ", Set(["need"]), nil),
            ("туув ащк ызуув ", [], TextSpan(location: 0, length: 4)),
            ("need ащк ызуув ", [], nil), ("друг ащк ызуув ", [], nil),
            ("друг туув ащк ызуув ", [], nil), ("ТУУВ ащк ызуув ", [], nil)
        ] {
            let edit = planner.completedWord(text, start: 0, cursor: text.utf16.count, source: .russian,
                lexicon: SystemLexicon(), exclusions: excluded, undone: undo)
            #expect(edit == nil || edit?.span.location != 0)
        }
    }

    @Test func webKitRerenderRejectionThenAppKit() async throws {
        // This WKWebView owns only our local synthetic fixture, no window,
        // accounts, network, OS input or access to any installed browser.
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .init(x: 0, y: 0, width: 720, height: 900), configuration: config)
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("BrowserFixture/index.html")
        let html = try String(contentsOf: fixture, encoding: .utf8)
        web.loadHTMLString(html, baseURL: nil)
        // Long synchronous spell-check benchmarks can occupy the main actor.
        // Count actual opportunities to load the page, not time off the actor.
        var loaded = false
        for _ in 0..<400 {
            if !web.isLoading, (try? await web.evaluateJavaScript("!!document.getElementById('chat')") as? Bool) == true {
                loaded = true
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(loaded)
        let snapshot = try await web.callAsyncJavaScript("""
            const el = document.getElementById('chat');
            el.focus();
            el.textContent = 'туув ';
            const before = el.firstChild;
            const s = getSelection();
            s.setBaseAndExtent(before,0,before,5);
            el.dispatchEvent(new InputEvent('input',{bubbles:true}));
            await new Promise(resolve=>setTimeout(resolve,80));
            if (el.firstChild===before || !s.isCollapsed || s.anchorOffset!==5) return null;
            return el.textContent;
            """, arguments: [:], in: nil, contentWorld: .page)
        let input = try #require(snapshot as? String)
        #expect(input == "туув ")
        // Inject a no-op AX acknowledgement on this synthetic snapshot.
        // We are not claiming this is the system accessibility bridge.
        let e = LocalEditor()
        let c = try controller(e)
        e.open(input)
        e.behavior = .ignores
        space(c)
        #expect(e.view.string == input && e.writes == 1 && c.confirmedEdits == 0)
        c.resetInputContext()
        e.open("Ghbdtn ", native: true)
        e.language = .english
        e.behavior = .accepts
        space(c)
        #expect(e.view.string == "Привет " && c.confirmedEdits == 1 && c.boundariesReceived == 2)
    }

    @Test func confirmedTextWithLostCaretRequiresExplicitVerifiedUndo() throws {
        for continued in [false, true] {
            let e = LocalEditor()
            let c = try controller(e)
            e.open("Ghbdtn ")
            e.language = .english
            e.behavior = .lostCaret
            space(c)
            #expect(e.view.string == "Привет ")
            #expect(e.view.selectedRange().location == 0)
            #expect(e.writes == 1 && e.switches == 0 && c.confirmedEdits == 0)
            e.behavior = .accepts
            e.view.setSelectedRange(NSRange(location: 7, length: 0))
            if continued {
                e.append("а")
                e.view.setSelectedRange(NSRange(location: 7, length: 0))
            }
            c.undo()
            #expect(e.view.string == (continued ? "Привет а" : "Ghbdtn "))
            #expect(e.writes == (continued ? 1 : 2))
        }
    }

    @Test func revokedDuringSelectionStopsAllFurtherIO() throws {
        let e = LocalEditor()
        let c = try controller(e)
        e.open("Ghbdtn ")
        e.language = .english
        e.behavior = .revoke
        space(c)
        #expect(!e.trusted && e.revokedAccesses == 0 && e.writes == 0)
        e.trusted = true
        e.open("Ghbdtn ", native: true)
        e.behavior = .accepts
        space(c)
        #expect(e.view.string == "Привет " && c.automaticEnabled && c.earlyEnabled)
    }

    @Test func watchdogWithoutCapitalizationNeverReplaysAndStopsOnPause() async throws {
        let e = LocalEditor()
        let c = ManualCorrectionController(editor: e, model: try requireModel(), features: [.layout])
        let monitor = InputMonitor()
        var reconnects = 0
        #expect(!c.capitalizationEnabled && c.canCheckDelivery)
        #expect(FirstLetterTap.isSpace(UInt16(kVK_Space), flags: [], repeating: false))
        #expect(!FirstLetterTap.isSpace(UInt16(kVK_ANSI_A), flags: [], repeating: false))
        #expect(!FirstLetterTap.isSpace(UInt16(kVK_Space), flags: .maskCommand, repeating: false))
        func arm() {
            monitor.witness(eligible: { c.canCheckDelivery }, reconnect: { reconnects += 1 })
        }
        arm()
        monitor.observed()
        arm()
        arm()
        try await Task.sleep(for: .milliseconds(420))
        #expect(reconnects == 1 && e.reads == 0 && e.writes == 0)
        arm()
        c.pauseFunctions(for: .thirtyMinutes)
        try await Task.sleep(for: .milliseconds(420))
        #expect(reconnects == 1 && !c.canCheckDelivery)
        c.resumeFunctions()
        e.trusted = false
        c.refreshPermission()
        #expect(!c.canCheckDelivery && c.automaticEnabled)
        e.trusted = true
        c.refreshPermission()
        #expect(c.canCheckDelivery && !c.capitalizationEnabled)
    }

    @Test func translationCancellationAndFocusValidation() async throws {
        let editor = LocalEditor()
        editor.open("hello", native: true)
        editor.view.setSelectedRange(NSRange(location: 0, length: 5))
        let session = EditorSession(editor: editor, available: { true }, effectiveAutomatic: { _ in true })
        let context = try #require(session.focusedContext())
        let translations = TranslationService()
        var published: [String] = []
        func start() -> Task<Void, Never> {
            translations.start(original: "hello", source: .english, context: context, session: session,
                allowed: { true }, perform: { "привет" }, completion: { result in
                    switch result {
                    case .ready(let edit): published.append(edit.replacement)
                    case .stale: published.append("stale")
                    case .failed: Issue.record("Unexpected failure")
                    }
                })
        }
        let cancelled = start()
        let current = start()
        await cancelled.value
        await current.value
        #expect(published == ["привет"])
        let stale = start()
        editor.open("hello", native: true)
        await stale.value
        #expect(published == ["привет", "stale"])
    }

    @Test func deferredSoundClaimAndPause() async {
        let e = LocalEditor()
        var sounds = 0
        let feedback = FeedbackService { sounds += 1 }
        feedback.automatic(pid: 8, field: e.field, span: .init(location: 0, length: 1), deferred: true)
        feedback.automatic(pid: 8, field: e.field, span: .init(location: 0, length: 5))
        #expect(sounds == 0)
        feedback.stop()
        await Task.yield()
        #expect(sounds == 0)
        feedback.boundary()
        feedback.nextLetter()
        feedback.automatic(pid: 8, field: e.field, span: .init(location: 6, length: 2))
        feedback.automatic(pid: 8, field: e.field, span: .init(location: 6, length: 5))
        #expect(sounds == 1)
    }

    @Test func applicationRouteMatrixUsesOneWriteAndPreservesSuffix() throws {
        for (bundle, native, search, leaf, keyboard, budget) in [
            ("com.apple.safari", true, true, false, false, 0.175),
            ("com.google.chrome", true, true, false, false, 0.175),
            ("ru.yandex.desktop.yandex-browser", true, true, false, false, 0.175),
            ("com.google.chrome", false, true, true, false, 0.45),
            ("com.google.chrome", false, false, true, false, 0.45),
            ("com.openai.codex", false, false, false, true, 0.45),
            ("ru.keepcoder.telegram", false, false, false, false, 0.175),
            ("com.apple.textedit", false, false, false, false, 0.175),
            ("com.apple.finder", true, false, false, false, 0.175),
            ("com.apple.campo", true, true, false, false, 0.175)
        ] {
            let e = LocalEditor()
            let c = try controller(e)
            let tail = bundle == "com.apple.finder" ? ".txt" : ""
            e.open("Ghbdtn " + tail, leaf: leaf)
            e.front = (700001, bundle)
            e.language = .english
            e.nativeField = native
            e.isSearch = search
            e.keyboardEditingAvailable = true
            e.view.setSelectedRange(NSRange(location: 7, length: 0))
            let access = try #require(e.access(e.field, bundleID: bundle, automatic: true, compatibility: .automatic))
            #expect(EditWindow.budget(for: access) == budget, "\(bundle)")
            space(c)
            #expect(e.view.string == "Привет " + tail, "\(bundle)")
            #expect(e.view.selectedRange() == NSRange(location: 7, length: 0), "\(bundle)")
            #expect(e.keyboardWrites == (keyboard ? 1 : 0), "\(bundle)")
            #expect(e.writes + e.keyboardWrites == 1 && c.confirmedEdits == 1, "\(bundle)")
        }
    }

    @Test func observationWindowRejectsRevokedPermission() throws {
        let e = LocalEditor()
        e.open("Ghbdtn ")
        let session = EditorSession(editor: e, available: { true }, effectiveAutomatic: { _ in true })
        let context = try #require(session.focusedContext(automatic: true))
        let window = EditWindow(session: session, context: context)
        e.trusted = false
        #expect(window.settle?(1) == false)
        #expect(session.string(in: e.field, span: .init(location: 0, length: 6)) == nil)
        #expect(session.write(kAXValueAttribute, on: e.field, value: "test" as CFString) != .success)
        #expect(e.reads == 0 && e.revokedAccesses == 0 && e.writes == 0)
    }

    @Test func explicitDiagnosticFollowsFocusAndReplacesOnlyTheTestQuery() async throws {
        let e = LocalEditor()
        let c = ManualCorrectionController(editor: e, model: try requireModel(), features: [.layout],
                                           diagnosticDelay: .milliseconds(5))
        c.testBrowserSearch()
        c.testBrowserSearch()
        e.open("туув ", leaf: true)
        e.isSearch = true
        try await Task.sleep(for: .milliseconds(60))
        #expect(e.writes == 1 && e.view.string == "need ")
        #expect(c.browserTestStatus.contains("замена подтверждена"))
        e.open("тест ", leaf: true)
        c.testBrowserSearch()
        try await Task.sleep(for: .milliseconds(60))
        #expect(e.writes == 1 && e.view.string == "тест ")
        #expect(!c.browserTestStatus.contains("тест "))
    }

    @Test func pendingDiagnosticRespectsSecureInputRevocationAndPause() async throws {
        let e = LocalEditor()
        let c = ManualCorrectionController(editor: e, model: nil, features: [.layout],
                                           diagnosticDelay: .milliseconds(5))
        e.open("туув ", leaf: true)
        e.isSearch = true
        c.testBrowserSearch()
        e.secure = true
        try await Task.sleep(for: .milliseconds(60))
        #expect(c.browserTestStatus.contains("Secure Input"))
        e.secure = false
        c.testBrowserSearch()
        e.trusted = false
        c.refreshPermission()
        e.trusted = true
        c.refreshPermission()
        try await Task.sleep(for: .milliseconds(60))
        #expect(c.browserTestStatus.contains("отменена"))
        c.testBrowserSearch()
        c.pauseFunctions(until: Date().addingTimeInterval(30))
        c.resumeFunctions()
        try await Task.sleep(for: .milliseconds(60))
        #expect(c.browserTestStatus.contains("отменена"))
        #expect(e.reads == 0 && e.writes == 0)
    }

    @Test func spellingPreviewUsesThePlannerAndRespectsExclusions() throws {
        struct Responses: SpellingLexicon {
            func status(of word: String, in language: InputLanguage) -> WordStatus {
                ["привет", "пресет", "receive"].contains(word) ? .known : .unknown
            }
            func suggestions(for word: String, in language: InputLanguage) -> [String] {
                language == .russian ? ["пресет", "привет"] : ["receive"]
            }
            func correction(for word: String, in language: InputLanguage) -> String? {
                language == .russian ? "привет" : "receive"
            }
        }
        let service = DiagnosticsService(delay: .zero)
        let planner = SpellingPlanner(model: try requireModel())
        func preview(_ phrase: String, excluding: Set<String> = []) -> String? {
            service.previewSpelling(phrase, planner: planner, lexicon: Responses()) { _ in excluding }
        }
        #expect(preview("превет") == "привет")
        #expect(preview("recieve") == "receive")
        #expect(preview("превет", excluding: ["превет"]) == nil)
        #expect(preview("превет", excluding: ["привет"]) == nil)
        #expect(preview("user@recieve.org") == nil)
    }

    @Test func settingsPreviewsNeedNoEditorAccess() throws {
        let e = LocalEditor()
        e.trusted = false
        e.secure = true
        let c = ManualCorrectionController(editor: e, model: try requireModel(), features: [])
        #expect(c.previewAutomatic("туув", source: .russian) == "need")
        #expect(c.previewAutomatic("ghbdtn", source: .english) == "привет")
        // Exercise the public entry point with real AppKit dictionaries. The
        // live "превет" check also remains mandatory in SpellingTests.
        #expect(c.previewSpelling("Замечтательно") == "Замечательно")
        #expect(c.previewSpelling("recieve") == "receive")
        #expect(e.reads == 0 && e.revokedAccesses == 0 && e.writes == 0)
    }
}
