import AppKit
import ApplicationServices
import Carbon
import Combine
import KeySailCore

/// Manual hotkeys and separately opt-in Space boundary correction.
/// Never stores keyboard events, reads passwords, inspects clipboard or sends text.
@MainActor
public final class ManualCorrectionController: ObservableObject {
    @Published public private(set) var shortcutBindings: [ShortcutAction: ShortcutChord] = ShortcutChord.defaults
    @Published public private(set) var appExceptions: [AppException] = []
    @Published public private(set) var caseEnabled = false
    @Published public private(set) var caseMessage = ""
    @Published public private(set) var translationEnabled = false
    @Published public private(set) var translationMessage = "Проверка языков…"
    @Published public private(set) var translationReady = false
    @Published public private(set) var translationDownloadRequired = false
    @Published public private(set) var translating = false
    public var translationSupportedOS: Bool { LocalTranslation.supportedOS }
    @Published public private(set) var enabled = false
    @Published public private(set) var message = "Ручной режим выключен."
    @Published public private(set) var trusted = AXIsProcessTrusted()
    @Published public private(set) var automaticEnabled = false
    @Published public private(set) var automaticMessage = "Автоматический режим выключен."
    @Published public private(set) var automaticStatus = "Ожидание ввода"
    @Published public private(set) var monitorStatus = "Наблюдатель не запущен"
    @Published public private(set) var initialStatus = "Первая буква ещё не проверялась"
    @Published public private(set) var lastIssue = ""
    @Published public private(set) var boundariesReceived = 0
    @Published public private(set) var confirmedEdits = 0
    private let editor: any EditorEnvironment
    private var monitorProbe: Task<Void, Never>?
    private var monitorHealth = BoundaryHealth()
    @Published public private(set) var earlyEnabled = false
    @Published public private(set) var substitutionEnabled = false
    @Published public private(set) var substitutionRules: [TextSubstitutionRule] = []
    @Published public private(set) var capitalizationEnabled = false
    @Published public private(set) var firstLetterInputReady = false
    @Published public private(set) var spellingEnabled = false
    @Published public private(set) var spellingMessage = ""
    @Published public private(set) var pausedUntil: Date?
    public var isPaused: Bool { pausedUntil != nil }
    private let pausePreferences = PausePreferences()
    private var pauseTask: Task<Void, Never>?
    private var pausedSelection: Set<AppFeature> = []

    @Published public private(set) var soundEnabled = true
    public var soundAvailable: Bool { correctionFeedback?.available == true }
    private let feedbackPreferences = FeedbackPreferences()
    private var correctionFeedback: CorrectionFeedback?
    private var successfulFeedback: @MainActor () -> Void = {}
    private struct FeedbackField: Equatable {
        let pid: pid_t
        let field: AXUIElement
        static func == (lhs: Self, rhs: Self) -> Bool { lhs.pid == rhs.pid && CFEqual(lhs.field, rhs.field) }
    }
    private var wordFeedback = WordFeedbackGate<FeedbackField>()
    @Published public private(set) var learningEnabled = false
    @Published public private(set) var learnedCount = 0
    @Published public private(set) var frequencyModelAvailable = false
    @Published public private(set) var userDictionaryEntries: [UserDictionaryEntry] = []

    private var hotKeys: HotKeys?
    private let shortcutStore = ShortcutStore()
    private var recordingShortcut = false
    private var recent: Undo?
    private let casePlanner = CaseEditPlanner()
    private let translationPlanner = TranslationEditPlanner()
    private var translationTask: Task<Void, Never>?
    private var translationGeneration = UUID()
    private var undoneRange: (context: Context, span: TextSpan, expires: Date)?
    private var expiry: Task<Void, Never>?
    private let planner = ManualEditPlanner()
    private var activationToken: NSObjectProtocol?
    private var boundaryMonitor: WordBoundaryMonitor?
    // Only the current field and the alternative write capability; never text.
    private var routePreference: (pid: pid_t, field: AXUIElement, route: EditorAccess.Write)?
    private var lastWriteStatus = ""
    private var pendingBoundary: PendingBoundary?
    private var boundaryTask: Task<Void, Never>?
    private let automaticPlanner: AutomaticEditPlanner
    private let spellingPlanner: SpellingPlanner
    private let spellingPreferences = SpellingPreferences()
    private let featurePreferences = FeaturePreferences()
    // Isolated fixture controllers never modify the application's preferences.
    private var persistFeaturePreferences = false
    private var restoringFeatures = false
    private var suspendingFeatures = false
    private var spellingBoundary: SpellingBoundary?
    private var missedCapitalization: SpellingBoundary?
    public private(set) var spellingStatistics = SpellingStatistics()
    private let capitalizationPlanner = CapitalizationPlanner()
    private var firstLetterTap: FirstLetterTap?
    private var substitutionPlanner = TextSubstitutionPlanner()
    private let substitutionStore = TextSubstitutionStore()
    private var substitutionExclusions: Set<String> = []
    private var boundaryEnabled: Bool { automaticEnabled || spellingEnabled || capitalizationEnabled || substitutionEnabled }
    private let learned = LearnedExceptions()
    private let dictionaryStore = UserDictionaryStore()
    private var vocabulary = UserVocabulary()
    private var earlyTask: Task<Void, Never>?
    private let appStore = AppExceptionStore()
    private var appPolicy = ApplicationPolicy()

    // Keep only field identity and a possible Space position, never a token.
    private struct SpellingBoundary {
        let context: Context
        let source: InputLanguage
        let time: Date
    }

    private struct PendingBoundary {
        let spelling: Bool
        let previous: ClosedRange<Int>?
        let missedCase: ClosedRange<Int>?
        let context: Context
        let source: InputLanguage
        let time: Date
    }

    private struct Context {
        let pid: pid_t
        let bundleID: String
        let automatic: Bool
        let field: AXUIElement
        let access: EditorAccess
        let selection: TextSpan
    }
    private struct Undo {
        let context: Context
        let edit: ManualEdit
        let expectedSelection: TextSpan
        let expires: Date
        let sourceChange: InputSourceController.Change?
        let automatic: Bool
        let learnedLanguage: InputLanguage
        let tokenEdit: Bool
        let learnFromUndo: Bool
        let readLimit: Int
    }

    init(editor: any EditorEnvironment, model: FrequencyLanguageModel?, features: Set<AppFeature>,
         onSuccessfulEdit: @escaping @MainActor () -> Void = {}) {
        self.editor = editor
        successfulFeedback = onSuccessfulEdit
        automaticPlanner = AutomaticEditPlanner(model: model)
        spellingPlanner = SpellingPlanner(model: model)
        frequencyModelAvailable = model != nil
        enabled = !features.isEmpty
        automaticEnabled = features.contains(.layout)
        earlyEnabled = features.contains(.early)
        capitalizationEnabled = features.contains(.capitalization)
        spellingEnabled = features.contains(.spelling)
        substitutionEnabled = features.contains(.substitution)
    }

    public convenience init() {
        let url = Bundle.main.url(forResource: "LanguageModel", withExtension: "json")
        let model = url.flatMap { try? FrequencyLanguageModel(contentsOf: $0) }
        self.init(editor: MacEditorEnvironment(), model: model, features: [])
        persistFeaturePreferences = true
        soundEnabled = feedbackPreferences.enabled
        let feedback = CorrectionFeedback()
        correctionFeedback = feedback
        successfulFeedback = { [weak feedback] in feedback?.play() }
        learningEnabled = learned.enabled
        learnedCount = learned.count
        refreshVocabulary()
        refreshSubstitutions()
        refreshAppPolicy()
        shortcutBindings = shortcutStore.bindings
        if let deadline = pausePreferences.deadline() {
            pausedSelection = featurePreferences.saved ?? []
            pausedUntil = deadline
            schedulePauseExpiry()
        }
    }

    private func refreshAppPolicy() {
        appExceptions = appStore.entries
        appPolicy = ApplicationPolicy(exceptions: appExceptions)
        clearBoundary()
        earlyTask?.cancel()
        cancelTranslation()
        clearUndo()
        undoneRange = nil
    }

    public func addAppException(bundleID: String, name: String) -> String? {
        let id = appStore.add(bundleID: bundleID, name: name)
        refreshAppPolicy()
        return id
    }

    public func setAppException(_ id: String, disabled: Set<AppFeature>) {
        appStore.setDisabled(disabled, for: id)
        refreshAppPolicy()
    }

    public func setCompatibility(_ mode: EditorCompatibility, for id: String) {
        appStore.setCompatibility(mode, for: id)
        refreshAppPolicy()
    }

    public func removeAppException(_ id: String) {
        appStore.remove(id)
        refreshAppPolicy()
    }

    private func appAllows(_ feature: AppFeature) -> Bool {
        guard !isPaused, !editor.secure, let id = editor.front?.bundle else { return false }
        return appPolicy.allows(feature, in: id)
    }

    private func effectiveAutomatic(_ feature: AppFeature) -> Bool {
        let on: Bool
        switch feature {
        case .layout: on = automaticEnabled
        case .early: on = automaticEnabled && earlyEnabled
        case .spelling: on = spellingEnabled
        case .capitalization: on = capitalizationEnabled
        case .substitution: on = substitutionEnabled
        default: return false
        }
        return on && appAllows(feature)
    }

    private func refreshSubstitutions() {
        substitutionRules = substitutionStore.rules
        substitutionPlanner = TextSubstitutionPlanner(rules: substitutionRules)
        substitutionExclusions = Set(substitutionRules.map { $0.trigger.lowercased() })
    }

    public func saveSubstitution(_ trigger: String, replacement: String, editing id: String? = nil) -> String? {
        switch substitutionStore.save(trigger, replacement: replacement, editing: id) {
        case .saved: refreshSubstitutions(); return nil
        case .invalid: return "Комбинация: 1–48 символов без пробелов. Замена: 1–128 символов, без крайних пробелов."
        case .duplicate: return "Такая комбинация уже существует."
        case .limit: return "Достигнут лимит 500 правил."
        }
    }

    public func removeSubstitution(_ rule: TextSubstitutionRule) {
        substitutionStore.remove(rule)
        refreshSubstitutions()
    }

    private func refreshVocabulary() {
        userDictionaryEntries = dictionaryStore.entries
        vocabulary = UserVocabulary(entries: userDictionaryEntries)
    }

    public func addDictionaryEntry(_ text: String, kind: UserDictionaryEntry.Kind) -> String? {
        switch dictionaryStore.add(text, kind: kind) {
        case .added: refreshVocabulary(); return nil
        case .invalid: return "Введите одно слово (1–64 символа). Для словаря — русские или английские буквы."
        case .duplicate: return "Такая запись уже есть."
        case .limit: return "Достигнут лимит 2 000 записей."
        }
    }

    public func removeDictionaryEntry(_ entry: UserDictionaryEntry) {
        dictionaryStore.remove(entry)
        refreshVocabulary()
    }

    private var userLexicon: UserLexicon<SystemLexicon> {
        UserLexicon(base: SystemLexicon(), vocabulary: vocabulary)
    }

    private func exclusions(in source: InputLanguage) -> Set<String> {
        learned.words(in: source).union(vocabulary.exceptions).union(effectiveAutomatic(.substitution) ? substitutionExclusions : [])
    }

    /// Interactive preview operates only on the test field provided by the user.
    public func previewAutomatic(_ word: String, source: InputLanguage) -> String? {
        let suffix = word + " "
        return automaticPlanner.completedWord(suffix, start: 0, cursor: suffix.utf16.count,
            source: source, lexicon: userLexicon, exclusions: exclusions(in: source),
            contextExclusions: exclusions(in: source.opposite))?.replacement
    }

    public func setSoundEnabled(_ value: Bool) {
        guard !isPaused || suspendingFeatures else { return }
        soundEnabled = value
        wordFeedback.reset()
        if persistFeaturePreferences { feedbackPreferences.enabled = value }
        if !value { correctionFeedback?.stop() }
    }

    public func previewSound() { if !isPaused { correctionFeedback?.play() } }

    private func claimWordFeedback(pid: pid_t, field: AXUIElement, span: TextSpan) -> Bool {
        guard soundEnabled, !isPaused else { return false }
        return wordFeedback.claim(.init(pid: pid, field: field), span: span)
    }

    private func signalSuccessfulEdit() {
        // Explicit actions (manual correction, translation, undo) remain
        // independently audible and break the automatic word group.
        wordFeedback.reset()
        guard soundEnabled, !isPaused else { return }
        successfulFeedback()
    }

    public func setLearningEnabled(_ value: Bool) {
        guard !isPaused || suspendingFeatures else { return }
        learned.enabled = value
        learningEnabled = value
    }

    public func clearLearned() {
        learned.reset()
        learnedCount = 0
    }

    public func setEarlyEnabled(_ value: Bool) {
        guard !isPaused || suspendingFeatures else { return }
        if !value {
            earlyEnabled = false; earlyTask?.cancel()
            recordFeature(.early, enabled: false)
            return
        }
        guard automaticEnabled, frequencyModelAvailable else {
            automaticMessage = "Сначала включи автоматический режим; нужна частотная модель."
            return
        }
        earlyEnabled = true
        recordFeature(.early, enabled: true)
    }

    private var runtimeSelection: Set<AppFeature> {
        var selected: Set<AppFeature> = []
        if enabled { selected.insert(.manualLayout) }
        if automaticEnabled { selected.insert(.layout) }
        if earlyEnabled { selected.insert(.early) }
        if spellingEnabled { selected.insert(.spelling) }
        if capitalizationEnabled { selected.insert(.capitalization) }
        if substitutionEnabled { selected.insert(.substitution) }
        if caseEnabled { selected.insert(.caseChange) }
        if translationEnabled { selected.insert(.translation) }
        return selected
    }

    /// Checkmarks continue to display the user's choices while input is paused.
    public func featureSelected(_ feature: AppFeature) -> Bool {
        (isPaused ? pausedSelection : runtimeSelection).contains(feature)
    }

    public func pauseFunctions(for period: PausePeriod) {
        pauseFunctions(until: period.deadline())
    }

    func pauseFunctions(until deadline: Date) {
        guard deadline > Date() else { return }
        if !isPaused {
            pausedSelection = persistFeaturePreferences ? (featurePreferences.saved ?? runtimeSelection) : runtimeSelection
        }
        pausedUntil = deadline
        if persistFeaturePreferences { pausePreferences.save(deadline) }
        // Unlike the manual master toggle, runtime cleanup never writes the
        // user's feature selection. Release the chords and stop both global
        // observers so no key is consumed, read or changed during the pause.
        disable()
        browserTestTask?.cancel(); browserTestTask = nil
        correctionFeedback?.stop()
        monitorStatus = "Все функции приостановлены"
        automaticStatus = "Ожидание окончания паузы"
        schedulePauseExpiry()
    }

    public func resumeFunctions() {
        guard isPaused else { return }
        pauseTask?.cancel(); pauseTask = nil
        let previous = pausedSelection
        pausedSelection = []
        pausedUntil = nil
        if persistFeaturePreferences {
            pausePreferences.save(nil)
            refreshPermission()
        } else {
            // Isolated fixture controller: no registration or system requests.
            enabled = previous.contains(.manualLayout) || !previous.isEmpty
            automaticEnabled = previous.contains(.layout)
            earlyEnabled = previous.contains(.early)
            spellingEnabled = previous.contains(.spelling)
            capitalizationEnabled = previous.contains(.capitalization)
            substitutionEnabled = previous.contains(.substitution)
            caseEnabled = previous.contains(.caseChange)
            translationEnabled = previous.contains(.translation)
        }
        automaticStatus = "Ожидание ввода"
    }

    private func schedulePauseExpiry() {
        pauseTask?.cancel()
        guard let deadline = pausedUntil else { return }
        // Check the wall-clock deadline, including after sleep or clock changes.
        pauseTask = Task { [weak self] in
            let seconds = max(0, min(60, deadline.timeIntervalSinceNow))
            if seconds > 0 { try? await Task.sleep(for: .seconds(seconds)) }
            guard !Task.isCancelled, let self, self.pausedUntil == deadline else { return }
            if let date = self.pausedUntil, date <= Date() { self.resumeFunctions() }
            else { self.schedulePauseExpiry() }
        }
    }

    public func refreshPermission() {
        trusted = AXIsProcessTrusted()
        if let deadline = pausedUntil {
            if deadline <= Date() { resumeFunctions() }
            return
        }
        // A transient permission/AX failure must not change user preferences.
        // Every operation checks live trust and secure-input before reading or writing.
        if !trusted { clearBoundary(); earlyTask?.cancel() }
        else { restorePreferredFeatures() }
    }

    private func recordFeature(_ feature: AppFeature, enabled: Bool) {
        guard persistFeaturePreferences, !restoringFeatures, !suspendingFeatures else { return }
        featurePreferences.set(feature, enabled: enabled)
    }

    /// Restore the user's desired settings only after permission exists.
    /// Registration failures never overwrite the requested settings; a later
    /// status refresh/launch can retry the missing modes.
    private func restorePreferredFeatures() {
        guard !isPaused, persistFeaturePreferences, trusted, !restoringFeatures, !suspendingFeatures else { return }
        restoringFeatures = true
        defer { restoringFeatures = false }
        let desired = featurePreferences.initialize(legacySpelling: spellingPreferences.explicitEnabled)
        if desired.contains(.manualLayout), !enabled { setEnabled(true) }
        guard enabled else { return }
        if desired.contains(.layout), !automaticEnabled { setAutomaticEnabled(true) }
        if desired.contains(.early), !earlyEnabled { setEarlyEnabled(true) }
        if desired.contains(.spelling), !spellingEnabled { setSpellingEnabled(true) }
        if desired.contains(.capitalization), !capitalizationEnabled { setCapitalizationEnabled(true) }
        if desired.contains(.substitution), !substitutionEnabled { setSubstitutionEnabled(true) }
        if desired.contains(.caseChange), !caseEnabled { setCaseEnabled(true) }
        if desired.contains(.translation), !translationEnabled { setTranslationEnabled(true) }
    }

    public func requestPermission() {
        // User navigates to the system control and grants access themselves.
        trusted = AXIsProcessTrusted()
        if !trusted {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
            message = "Разреши KeySail в «Конфиденциальность и безопасность» → «Управление устройством и доступ к данным» (или «Универсальный доступ»), затем обнови статус."
        }
    }

    public func shortcutKeys(_ action: ShortcutAction) -> [String] {
        shortcutBindings[action]?.keys ?? ["Не задано"]
    }

    public func shortcutText(_ action: ShortcutAction) -> String {
        shortcutBindings[action]?.display ?? "Не задано"
    }

    private func activeShortcuts(_ bindings: [ShortcutAction: ShortcutChord]) -> [ShortcutAction: ShortcutChord] {
        bindings.filter { action, _ in
            switch action {
            case .convert, .undo: true
            case .translate: translationEnabled
            case .changeCase: caseEnabled
            default: true
            }
        }
    }

    public func setShortcut(_ action: ShortcutAction, chord: ShortcutChord?) -> String? {
        guard !isPaused else { return "Возобнови функции перед изменением горячих клавиш." }
        var next = shortcutBindings
        next[action] = chord
        guard ShortcutChord.validConfiguration(next) else {
            if let chord, let occupied = shortcutBindings.first(where: { $0.key != action && $0.value == chord }) {
                return "Сочетание уже назначено: \(occupied.key.title)."
            }
            return "Нужно уникальное сочетание минимум с двумя модификаторами."
        }
        if let chord, shortcutBindings[action] != chord,
           (!enabled || activeShortcuts(next)[action] == nil),
           !HotKeys.canRegister(chord, action: action) { return "Сочетание занято системой или другим приложением." }
        return installShortcuts(next)
    }

    public func resetShortcuts() -> String? {
        guard !isPaused else { return "Возобнови функции перед изменением горячих клавиш." }
        return installShortcuts(ShortcutChord.defaults)
    }

    private func installShortcuts(_ next: [ShortcutAction: ShortcutChord]) -> String? {
        guard !recordingShortcut, ShortcutChord.validConfiguration(next) else { return "Заверши запись сочетания." }
        do {
            try hotKeys?.replace(activeShortcuts(next))
        } catch HotKeys.Failure.restoration {
            disable()
            return "Не удалось восстановить клавиши. Режимы приостановлены; включи их заново."
        } catch { return "Сочетание занято системой или другим приложением. Прежние клавиши сохранены." }
        guard shortcutStore.save(next) else {
            try? hotKeys?.replace(activeShortcuts(shortcutBindings))
            return "Не удалось сохранить сочетания."
        }
        shortcutBindings = shortcutStore.bindings
        if enabled { message = "\(shortcutText(.convert)) — исправить, \(shortcutText(.undo)) — отменить." }
        return nil
    }

    /// Local settings-only recording: release our own chords so they cannot
    /// consume the pressed key. No global capture; auto work pauses meanwhile.
    public func beginShortcutRecording() -> Bool {
        guard !isPaused, !recordingShortcut else { return false }
        clearBoundary()
        earlyTask?.cancel()
        cancelTranslation()
        do { try hotKeys?.replace([:]) } catch { return false }
        recordingShortcut = true
        return true
    }

    public func endShortcutRecording() -> Bool {
        guard recordingShortcut else { return true }
        recordingShortcut = false
        do {
            try hotKeys?.replace(activeShortcuts(shortcutBindings))
            return true
        } catch {
            disable()
            return false
        }
    }

    public func setEnabled(_ value: Bool) {
        guard !isPaused || suspendingFeatures else { return }
        if !value {
            spellingPreferences.enabled = false
            disable()
            recordFeature(.manualLayout, enabled: false)
            return
        }
        guard !enabled else { return }
        refreshPermission()
        // The permission refresh can restore the desired modes, including
        // their hotkey registration. Do not register a second time.
        guard !enabled else { return }
        guard trusted else { message = "Сначала предоставь универсальный доступ."; return }
        do {
            hotKeys = try HotKeys(bindings: activeShortcuts(shortcutBindings)) { [weak self] action in
                guard self?.isPaused == false else { return }
                switch action {
                case .convert: self?.convert()
                case .undo: self?.undo()
                case .translate: self?.translateSelection()
                case .changeCase: self?.changeSelectedCase()
                case .toggleLayout: if let self { self.setAutomaticEnabled(!self.automaticEnabled) }
                case .toggleEarly: if let self { self.setEarlyEnabled(!self.earlyEnabled) }
                case .toggleSpelling: if let self { self.setSpellingEnabled(!self.spellingEnabled) }
                case .toggleCapitalization: if let self { self.setCapitalizationEnabled(!self.capitalizationEnabled) }
                case .toggleSubstitution: if let self { self.setSubstitutionEnabled(!self.substitutionEnabled) }
                }
            }
            activationToken = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.resetInputContext()
                    if let self, self.enabled, self.boundaryEnabled, self.editor.front?.pid != ProcessInfo.processInfo.processIdentifier {
                        self.installFirstLetterTap()
                        if self.boundaryMonitor == nil { self.restartBoundaryMonitorIfNeeded() }
                    }
                    self?.cancelTranslation()
                    if NSWorkspace.shared.frontmostApplication?.processIdentifier != ProcessInfo.processInfo.processIdentifier { _ = self?.endShortcutRecording() }
                }
            }
            enabled = true
            recordFeature(.manualLayout, enabled: true)
            message = "\(shortcutText(.convert)) — исправить, \(shortcutText(.undo)) — отменить."
        } catch {
            hotKeys = nil
            message = "Горячие клавиши заняты или недоступны."
        }
    }

    public func setCaseEnabled(_ value: Bool) {
        guard !isPaused || suspendingFeatures else { return }
        if !value {
            try? hotKeys?.set(.changeCase, chord: nil)
            caseEnabled = false
            recordFeature(.caseChange, enabled: false)
            caseMessage = ""
            return
        }
        guard !caseEnabled else { return }
        if !enabled { setEnabled(true) }
        guard enabled, !caseEnabled, let hotKeys else { return }
        do {
            try hotKeys.set(.changeCase, chord: shortcutBindings[.changeCase])
            caseEnabled = true
            recordFeature(.caseChange, enabled: true)
            caseMessage = ""
        } catch { caseMessage = "Сочетание \(shortcutText(.changeCase)) занято." }
    }

    private func changeSelectedCase() {
        guard enabled, caseEnabled, appAllows(.caseChange) else { return }
        cancelTranslation()
        clearBoundary()
        earlyTask?.cancel()
        clearUndo()
        guard let context = focusedContext(), (1...CaseEditPlanner.maxSource).contains(context.selection.length),
              let original = string(in: context.field, span: context.selection, limit: CaseEditPlanner.maxSource),
              let edit = casePlanner.selected(original, span: context.selection,
                      layout: InputSourceController.selectedLanguage() ?? .english) else {
            return reject("Выдели текст с буквами (до 2 000 символов).")
        }
        apply(edit, in: context, automatic: false, changeLayout: false, caseChange: true)
    }

    public func refreshTranslationAvailability() async {
        let status = await LocalTranslation.availability()
        translationReady = status == .installed
        translationDownloadRequired = status == .downloadRequired
        switch status {
        case .installed: translationMessage = "Локальные языки RU/EN готовы."
        case .downloadRequired: translationMessage = "Загрузи русский и английский языки."
        case .unavailable: translationMessage = "Локальный перевод требует macOS 26+ и доступных языков."
        }
    }

    public func setTranslationEnabled(_ value: Bool) {
        guard !isPaused || suspendingFeatures else { return }
        if !value {
            cancelTranslation()
            try? hotKeys?.set(.translate, chord: nil)
            translationEnabled = false
            recordFeature(.translation, enabled: false)
            return
        }
        guard translationSupportedOS, !translationEnabled else { return }
        if !enabled { setEnabled(true) }
        guard enabled, !translationEnabled, let hotKeys else { return }
        do {
            try hotKeys.set(.translate, chord: shortcutBindings[.translate])
            translationEnabled = true
            recordFeature(.translation, enabled: true)
        } catch { translationMessage = "Сочетание \(shortcutText(.translate)) занято." }
    }

    private func cancelTranslation() {
        if translating { translationMessage = translationReady ? "Локальные языки RU/EN готовы." : "Перевод отменён." }
        translationGeneration = UUID()
        translationTask?.cancel()
        translationTask = nil
        translating = false
    }

    private func translateSelection() {
        guard #available(macOS 26.0, *), enabled, translationEnabled, appAllows(.translation) else { return }
        cancelTranslation()
        clearBoundary()
        earlyTask?.cancel()
        guard translationReady else {
            translationMessage = "Сначала загрузи языки в настройках KeySail."
            return reject(translationMessage)
        }
        guard let context = focusedContext(), context.selection.length > 0,
              context.selection.length <= TranslationEditPlanner.maxSource,
              let original = string(in: context.field, span: context.selection, limit: TranslationEditPlanner.maxSource),
              let source = translationPlanner.sourceLanguage(original) else {
            return reject("Выдели русский или английский текст (до 2 000 символов).")
        }
        let generation = translationGeneration
        translating = true
        translationMessage = "Перевожу локально…"
        translationTask = Task { [weak self] in
            defer {
                if let self, self.translationGeneration == generation {
                    self.translating = false
                    self.translationTask = nil
                    if self.translationMessage == "Перевожу локально…" { self.translationMessage = "Локальные языки RU/EN готовы." }
                }
            }
            do {
                let translated = try await LocalTranslation.translate(original, from: source)
                guard !Task.isCancelled, let self, self.translationGeneration == generation,
                      self.translationEnabled, self.enabled, self.appAllows(.translation),
                      self.sameFocus(context, selection: context.selection),
                      self.string(in: context.field, span: context.selection, limit: TranslationEditPlanner.maxSource) == original,
                      let edit = self.translationPlanner.edit(original: original, translated: translated,
                                                             span: context.selection, source: source) else { return }
                self.apply(edit, in: context, automatic: false, changeLayout: false, translation: true)
                self.translationMessage = "Локальные языки RU/EN готовы."
            } catch {
                guard !Task.isCancelled, let self, self.translationGeneration == generation else { return }
                self.translationMessage = "Перевод недоступен. Проверь загруженные языки."
                self.reject(self.translationMessage)
            }
        }
    }

    public func setAutomaticEnabled(_ value: Bool) {
        guard !isPaused || suspendingFeatures else { return }
        if !value {
            stopAutomatic()
            recordFeature(.layout, enabled: false)
            return
        }
        guard !automaticEnabled else { return }
        guard ensureBoundaryMonitor() else {
            automaticMessage = "Не удалось включить автокоррекцию. Проверь разрешения и горячие клавиши."
            return
        }
        automaticEnabled = true
        recordFeature(.layout, enabled: true)
        automaticMessage = "Активен в совместимых приложениях."
    }

    /// User-entered test phrases only. Never read or edit the foreground app.
    public func previewSpelling(_ phrase: String) -> String? {
        let text = phrase.trimmingCharacters(in: .whitespacesAndNewlines) + " "
        let cursor = text.utf16.count
        guard cursor <= ManualEditPlanner.lookBehind else { return nil }
        for language in InputLanguage.allCases {
            let excluded = exclusions(in: language)
            let edit = spellingPlanner.completedWord(text, start: 0, cursor: cursor, source: language,
                lexicon: userLexicon, exclusions: excluded)
                ?? spellingPlanner.previousWord(text, start: 0, cursor: cursor, boundary: 0...cursor,
                    source: language, lexicon: userLexicon, exclusions: excluded)
            if let edit {
                return (String(text.dropLast()) as NSString).replacingCharacters(
                    in: NSRange(location: edit.span.location, length: edit.span.length), with: edit.replacement)
            }
        }
        return nil
    }

    public func setSpellingEnabled(_ value: Bool) {
        guard !isPaused || suspendingFeatures else { return }
        if !value {
            spellingPreferences.enabled = false
            spellingEnabled = false
            recordFeature(.spelling, enabled: false)
            spellingMessage = ""
            if !boundaryEnabled { stopBoundaryMonitor() }
            else { clearBoundary() }
            return
        }
        guard !spellingEnabled else { return }
        guard frequencyModelAvailable, ensureBoundaryMonitor() else {
            spellingMessage = "Нужны разрешение, горячие клавиши и языковая модель."
            return
        }
        spellingPreferences.enabled = true
        spellingEnabled = true
        recordFeature(.spelling, enabled: true)
        spellingMessage = ""
    }

    public func setCapitalizationEnabled(_ value: Bool) {
        guard !isPaused || suspendingFeatures else { return }
        if !value {
            capitalizationEnabled = false
            recordFeature(.capitalization, enabled: false)
            firstLetterTap?.stop()
            firstLetterTap = nil
            firstLetterInputReady = false
            cancelProbe()
            if !boundaryEnabled { stopBoundaryMonitor() }
            else { clearBoundary() }
            return
        }
        guard !capitalizationEnabled, ensureBoundaryMonitor() else { return }
        capitalizationEnabled = true
        recordFeature(.capitalization, enabled: true)
        installFirstLetterTap()
    }

    private func installFirstLetterTap() {
        guard capitalizationEnabled, AXIsProcessTrusted(), firstLetterTap?.active != true else { return }
        firstLetterTap?.stop()
        firstLetterTap = FirstLetterTap(initial: { [weak self] pid, bundle, code in
            self?.initialBeforeInput(pid, bundle, code)
        }, spaceWitness: { [weak self] in self?.checkMonitorDelivery() },
        onRecovery: { [weak self] active in
            self?.firstLetterInputReady = active
            self?.initialStatus = active ? "Обработка первой буквы восстановлена" : "Первая буква доступна только после пробела"
        })
        firstLetterInputReady = firstLetterTap?.active == true
        initialStatus = firstLetterInputReady ? "Первая буква ожидает пустого поля" : "Первая буква доступна только после пробела"
    }

    private func initialBeforeInput(_ pid: pid_t, _ bundle: String, _ code: UInt16) -> UInt16? {
        guard enabled, capitalizationEnabled, !recordingShortcut, !translating,
              appPolicy.allows(.capitalization, in: bundle), AXIsProcessTrusted(), !IsSecureEventInputEnabled()
        else { return nil }
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(45))
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.008)
        guard let element = copy(kAXFocusedUIElementAttribute, from: application),
              CFGetTypeID(element) == AXUIElementGetTypeID() else {
            initialStatus = "Первая буква пропущена — нет фокуса AX"
            return nil
        }
        let field = element as! AXUIElement
        AXUIElementSetMessagingTimeout(field, 0.008)
        guard AccessibleEditor.canCapitalize(field, bundleID: bundle, compatibility: appPolicy.compatibility(in: bundle))
        else {
            initialStatus = "Ввод без изменения — пустое поле сообщения не подтверждено"
            return nil
        }
        // Resolve a letter only after the control passes protection checks.
        guard !IsSecureEventInputEnabled(), ContinuousClock.now < deadline,
              let language = InputSourceController.selectedLanguage(),
              let uppercase = FirstLetterTap.uppercase(code: code, source: language) else { return nil }
        // At the first key the complete word is unknown. Defer any possible
        // vocabulary/exception/trigger prefix to the normal word planner.
        let protected = exclusions(in: language).union(exclusions(in: language.opposite))
        guard !FirstLetterTap.reserved(uppercase, source: language, words: protected,
                                       entries: userDictionaryEntries) else {
            initialStatus = "Возможное исключение — проверка после пробела"
            return nil
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              let current = copy(kAXFocusedUIElementAttribute, from: application), CFEqual(current, field),
              characterCount(on: field) == 0, range(on: field) == TextSpan(location: 0, length: 0),
              InputSourceController.selectedLanguage() == language,
              !IsSecureEventInputEnabled(), ContinuousClock.now < deadline else {
            initialStatus = "Первая буква пропущена — задержка или смена поля"
            return nil
        }
        initialStatus = "Заглавная передана с первой клавишей"
        // The event tap will deliver the modified physical key before the
        // main actor plays feedback; never perform audio work in its callback.
        // Claim synchronously so an early correction arriving before the
        // playback task cannot queue a second sound for this same word.
        if claimWordFeedback(pid: pid, field: field, span: .init(location: 0, length: 1)) {
            Task { @MainActor [weak self] in
                guard let self, self.soundEnabled, !self.isPaused else { return }
                self.successfulFeedback()
            }
        }
        return uppercase
    }

    private func cancelProbe() {
        monitorProbe?.cancel()
        monitorProbe = nil
        monitorHealth.observed()
    }

    // The existing capitalization tap sees Space before the passive monitor.
    // Probe only delivery. Never create a boundary or type a replacement here.
    private func checkMonitorDelivery() {
        guard enabled, capitalizationEnabled, !recordingShortcut, !translating,
              editor.front?.pid != ProcessInfo.processInfo.processIdentifier,
              AXIsProcessTrusted(), allowedAutomaticContext(), monitorHealth.witness() else { return }
        monitorProbe = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self else { return }
            let eligible = self.enabled && self.boundaryEnabled && AXIsProcessTrusted() && self.allowedAutomaticContext()
            guard self.monitorHealth.expired(stillEligible: eligible) else { return }
            self.lastIssue = "Наблюдатель не подтвердил пробел"
            self.restartBoundaryMonitorIfNeeded()
        }
    }

    public func reconnectInput() {
        guard !isPaused, enabled, boundaryEnabled else { return }
        refreshPermission()
        guard trusted else { monitorStatus = "Системный доступ недоступен"; return }
        clearBoundary()
        earlyTask?.cancel()
        restartBoundaryMonitorIfNeeded()
    }

    public func setSubstitutionEnabled(_ value: Bool) {
        guard !isPaused || suspendingFeatures else { return }
        if !value {
            substitutionEnabled = false
            recordFeature(.substitution, enabled: false)
            if !boundaryEnabled { stopBoundaryMonitor() } else { clearBoundary() }
            return
        }
        guard !substitutionEnabled, ensureBoundaryMonitor() else { return }
        substitutionEnabled = true
        recordFeature(.substitution, enabled: true)
    }

    private func ensureBoundaryMonitor() -> Bool {
        // Undo is mandatory for each automatic mode. Share one observer.
        if !enabled { setEnabled(true) }
        guard enabled, trusted else { return false }
        if boundaryMonitor != nil { return true }
        guard let monitor = WordBoundaryMonitor(onBoundary: { [weak self] in self?.handleBoundary($0) }) else { return false }
        boundaryMonitor = monitor
        monitorStatus = "Наблюдатель подключён, ожидается пробел"
        _ = SystemLexicon().status(of: "hello", in: .english)
        _ = SystemLexicon().status(of: "привет", in: .russian)
        return true
    }

    private func restartBoundaryMonitorIfNeeded() {
        cancelProbe()
        guard enabled, boundaryEnabled, AXIsProcessTrusted() else { return }
        installFirstLetterTap()
        guard let next = WordBoundaryMonitor(onBoundary: { [weak self] in self?.handleBoundary($0) }) else {
            monitorStatus = boundaryMonitor == nil ? "Наблюдатель недоступен" : "Переподключение не удалось, прежний наблюдатель сохранён"
            return
        }
        boundaryMonitor?.stop()
        boundaryMonitor = next
        monitorStatus = "Наблюдатель переподключён, ожидается пробел"
    }

    private func stopBoundaryMonitor() {
        cancelProbe()
        monitorStatus = "Наблюдатель остановлен"
        boundaryMonitor?.stop()
        boundaryMonitor = nil
        clearBoundary()
    }

    private func stopAutomatic() {
        undoneRange = nil
        earlyTask?.cancel()
        earlyTask = nil
        earlyEnabled = false
        automaticEnabled = false
        automaticMessage = "Автоматический режим выключен."
        if !boundaryEnabled { stopBoundaryMonitor() }
        else { clearBoundary() }
    }

    private func allowedAutomaticContext() -> Bool {
        AppFeature.automaticFeatures.contains { effectiveAutomatic($0) }
    }

    private func clearBoundary(keepWitness: Bool = false, reached: Bool = false) {
        if !keepWitness {
            spellingBoundary = nil
            missedCapitalization = nil
        }
        if pendingBoundary?.spelling == true && !reached { spellingStatistics.missed += 1 }
        pendingBoundary = nil
        boundaryTask?.cancel()
        boundaryTask = nil
    }

    // A foreground change invalidates pending work, not the global observer.
    func resetInputContext() {
        wordFeedback.reset()
        undoneRange = nil
        routePreference = nil
        clearUndo()
        clearBoundary()
        earlyTask?.cancel()
        firstLetterTap?.reset()
        cancelProbe()
    }

    func handleBoundary(_ boundary: WordBoundaryMonitor.Boundary) {
        guard !isPaused, boundaryEnabled, enabled, !translating, !recordingShortcut else { return }
        if case .began = boundary {
            wordFeedback.boundary()
            cancelProbe()
            if editor.trusted, allowedAutomaticContext() { monitorStatus = "Пробел получен" }
        }
        if case .pointerChanged = boundary {
            wordFeedback.reset()
            firstLetterTap?.reset()
            routePreference = nil
            clearBoundary()
            earlyTask?.cancel()
            return
        }
        if case .invalidated = boundary {
            wordFeedback.reset()
            clearBoundary()
            earlyTask?.cancel()
            return
        }
        // A later physical key may already be queued in the renderer. Do
        // not publish a stale replacement over it, even if AX still lags.
        if case .letterBegan = boundary {
            wordFeedback.nextLetter()
            earlyTask?.cancel()
            if pendingBoundary?.context.access.remote == true {
                lastIssue = "Следующая буква пришла раньше подтверждения пробела"
                if let pending = pendingBoundary, pending.context.access.plainValue,
                   effectiveAutomatic(.capitalization), sameFocusedElement(pending.context) {
                    missedCapitalization = SpellingBoundary(context: pending.context,
                        source: pending.source, time: pending.time)
                }
            } else if pendingBoundary != nil { attemptBoundary() }
            clearBoundary(keepWitness: true)
            return
        }
        if case .letterEnded = boundary, !effectiveAutomatic(.early) { return }
        if !editor.trusted {
            automaticStatus = "Системный доступ временно недоступен. Режимы сохранены."
            clearBoundary()
            earlyTask?.cancel()
            return
        }
        guard allowedAutomaticContext() else {
            if editor.secure { automaticStatus = "macOS защищает ввод. Режимы сохранены." }
            clearBoundary(); return
        }
        switch boundary {
        case .invalidated, .pointerChanged, .letterBegan:
            break
        case .letterEnded:
            scheduleEarlyCorrection()
        case .began:
            earlyTask?.cancel()
            let prior = spellingBoundary
            let missed = missedCapitalization
            clearBoundary()
            guard let context = focusedContext(automatic: true, anchorOnly: true),
                  context.selection.length == 0 || (context.access.browserSearch &&
                    characterCount(on: context.field) == context.selection.location + context.selection.length) else {
                automaticStatus = "Поле или позиция курсора недоступны. Операция пропущена."
                lastIssue = automaticStatus
                return
            }
            boundariesReceived &+= 1
            if let recent, recent.context.pid != context.pid || !CFEqual(recent.context.field, context.field) { clearUndo() }
            if let routePreference, routePreference.pid != context.pid || !CFEqual(routePreference.field, context.field) {
                self.routePreference = nil
            }
            guard let source = editor.language else {
                automaticStatus = "Текущая раскладка не распознана."
                return
            }
            automaticStatus = "Граница слова обнаружена"
            let now = Date()
            let spelling = !context.access.layoutOnly && effectiveAutomatic(.spelling)
            var previous: ClosedRange<Int>?
            if spelling {
                if let prior, prior.source == source, prior.context.pid == context.pid,
                   CFEqual(prior.context.field, context.field) {
                    previous = BoundaryTiming.spellingRetry(anchor: prior.context.selection.location,
                        cursor: context.selection.location, elapsed: now.timeIntervalSince(prior.time))
                }
                spellingBoundary = SpellingBoundary(context: context, source: source, time: now)
            }
            var missedCase: ClosedRange<Int>?
            if let missed, context.access.plainValue, missed.source == source,
               context.pid == missed.context.pid, CFEqual(context.field, missed.context.field) {
                missedCase = BoundaryTiming.spellingRetry(anchor: missed.context.selection.location,
                    cursor: context.selection.location, elapsed: now.timeIntervalSince(missed.time))
            }
            pendingBoundary = PendingBoundary(spelling: spelling, previous: previous, missedCase: missedCase,
                                               context: context, source: source, time: now)
            // Space might have already been inserted when the global monitor
            // fires. Otherwise retry briefly, without waiting for key release.
            attemptBoundary()
            guard pendingBoundary != nil else { return }
            boundaryTask = Task { [weak self] in
                for delay in BoundaryTiming.delays(remote: context.access.remote) {
                    try? await Task.sleep(for: .milliseconds(delay))
                    guard !Task.isCancelled, let self, self.pendingBoundary != nil else { return }
                    self.attemptBoundary()
                }
                if !Task.isCancelled, self?.pendingBoundary != nil {
                    self?.automaticStatus = "Редактор не подтвердил пробел. Операция пропущена."
                    self?.lastIssue = "Пробел или фокус AX не подтверждены вовремя"
                    self?.clearBoundary(keepWitness: true)
                }
            }
        case .ended:
            attemptBoundary()
            // Key-up can precede the renderer's first Space update.
            if pendingBoundary?.context.access.remote != true { clearBoundary(keepWitness: true) }
        }
    }

    private func attemptBoundary() {
        guard let pending = pendingBoundary else { return }
        guard boundaryEnabled, enabled, editor.trusted, allowedAutomaticContext(),
              Date().timeIntervalSince(pending.time) < 0.3,
              self.editor.language == pending.source else {
            clearBoundary(); return
        }
        guard let context = focusedContext(automatic: true) else {
            if pending.context.access.remote && sameFocusedElement(pending.context) { return }
            clearBoundary(); return
        }
        guard context.pid == pending.context.pid,
              CFEqual(context.field, pending.context.field) else { clearBoundary(); return }
        // If a remote editor has not yet consumed the physical Space over
        // its selected completion, wait for the real caret to collapse.
        guard context.selection.length == 0 else {
            if context.access.browserSearch && context.selection == pending.context.selection { return }
            clearBoundary(); return
        }
        let cursor = context.selection.location
        guard cursor > 0, cursor >= pending.context.selection.location,
              cursor - pending.context.selection.location <= 1 else {
            clearBoundary(keepWitness: cursor > pending.context.selection.location)
            return
        }
        let start = max(0, cursor - ManualEditPlanner.lookBehind)
        guard let rawSuffix = string(in: context.field, span: .init(location: start, length: cursor - start)) else {
            automaticStatus = "Редактор не подтвердил чтение диапазона. Операция пропущена."
            lastIssue = automaticStatus
            if !context.access.remote { clearBoundary() }
            return
        }
        guard !context.access.queryOnly || SearchTransaction.accepts(rawSuffix) else { clearBoundary(); return }
        let suffix = context.access.planningSuffix(rawSuffix)
        switch BoundaryTiming.state(anchor: pending.context.selection.location, cursor: cursor, endsInSpace: suffix.last == " ") {
        case .waiting: return
        case .discard: clearBoundary(keepWitness: true); return
        case .ready: clearBoundary(keepWitness: true, reached: true)
        }
        let protected = protectedRange(in: context)
        // Explicit rules win over inferred language, spelling and case;
        // never expand recursively or reinterpret a user-authored phrase.
        if !context.access.layoutOnly, effectiveAutomatic(.substitution), substitutionPlanner.matchingRule(suffix, start: start, cursor: cursor) != nil {
            spellingBoundary = nil
            if let edit = substitutionPlanner.completedWord(suffix, start: start, cursor: cursor,
                       source: pending.source, undone: protected) {
                apply(edit, in: context, automatic: true, changeLayout: false, substitution: true)
            }
            return
        }
        let layout = effectiveAutomatic(.layout) ? automaticPlanner.completedWord(suffix, start: start, cursor: cursor,
                 source: pending.source, lexicon: userLexicon,
                 exclusions: exclusions(in: pending.source),
                 contextExclusions: exclusions(in: pending.source.opposite),
                 undone: protected) : nil
        // Layout detection wins. A spelling edit is only a same-language
        // boundary correction; at most one edit is applied per Space.
        var spelling: ManualEdit?
        if !context.access.layoutOnly && layout == nil && pending.spelling && effectiveAutomatic(.spelling) {
            let excluded = exclusions(in: pending.source)
            spelling = spellingPlanner.completedWord(suffix, start: start, cursor: cursor,
                 source: pending.source, lexicon: userLexicon, exclusions: excluded, undone: protected)
            if spelling == nil, let previous = pending.previous {
                spelling = spellingPlanner.previousWord(suffix, start: start, cursor: cursor,
                    boundary: previous, source: pending.source, lexicon: userLexicon,
                    exclusions: excluded, undone: protected)
            }
            if spelling == nil { spellingStatistics.unchanged += 1 }
        }
        let appliedBefore = spellingStatistics.applied
        defer {
            if spelling != nil && appliedBefore == spellingStatistics.applied { spellingStatistics.blocked += 1 }
        }
        let wordEdit = layout ?? spelling
        var casing = wordEdit
        let spotlight = context.access.systemSearch && EditorAccess.spotlight(context.bundleID)
        if spotlight && effectiveAutomatic(.capitalization) {
            let protectedWords = exclusions(in: .english).union(exclusions(in: .russian))
            if let wordEdit {
                // No second edit or second sound: the correction owns both
                // the layout change and the initial capital.
                casing = capitalizationPlanner.queryStart(wordEdit, lexicon: userLexicon, exclusions: protectedWords)
            } else if let capital = capitalizationPlanner.completedWord(suffix, start: start, cursor: cursor,
                       lexicon: userLexicon, exclusions: protectedWords, undone: protected), capital.span.location == 0 {
                casing = capital
            }
        } else if !context.access.layoutOnly && effectiveAutomatic(.capitalization) {
            let protectedWords = exclusions(in: .english).union(exclusions(in: .russian))
            casing = capitalizationPlanner.completedWord(suffix, start: start, cursor: cursor,
                lexicon: userLexicon, exclusions: protectedWords, undone: protected, priorEdit: wordEdit)
            if casing == nil, start == 0, context.access.plainValue, let missed = pending.missedCase {
                casing = capitalizationPlanner.missedBoundary(suffix, boundary: missed, lexicon: userLexicon,
                    exclusions: protectedWords, undone: protected)
            }
        }
        guard let edit = casing else {
            automaticStatus = "Планировщик не предложил замену последнего слова"
            return
        }
        let caseOnly = wordEdit == nil
        let atBoundary = BoundaryTiming.endsAtBoundary(edit.span, cursor: cursor, suffix: suffix)
        if atBoundary && spelling == nil { spellingBoundary = nil }
        if !atBoundary {
            // Revalidate the adjacent evidence as well as the edit itself.
            guard allowedAutomaticContext(), sameFocus(context, selection: context.selection),
                  string(in: context.field, span: .init(location: start, length: cursor - start)) == rawSuffix
            else { return }
        }
        guard self.editor.language == pending.source else { return }
        apply(edit, in: context, automatic: true, changeLayout: layout != nil && atBoundary,
              spelling: spelling != nil, capitalization: caseOnly)
    }

    private func scheduleEarlyCorrection() {
        guard effectiveAutomatic(.early), allowedAutomaticContext(),
              let pid = editor.front?.pid, let source = editor.language,
              let focus = editor.focused(pid, timeout: 0.015) else { return }
        earlyTask?.cancel()
        // Wait for a tiny typing pause. A new key or focus change cancels it
        // before any token text is read.
        earlyTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(15))
            guard !Task.isCancelled, let self, self.effectiveAutomatic(.early),
                  self.allowedAutomaticContext(), self.editor.language == source,
                  let current = self.focusedContext(automatic: true, anchorOnly: true), current.pid == pid,
                  CFEqual(current.field, focus), current.selection.length == 0 || current.access.systemSearch else { return }
            let cursor = current.selection.location
            guard cursor > 0 else { return }
            let start = max(0, cursor - ManualEditPlanner.lookBehind)
            guard let suffix = self.string(in: current.field, span: .init(location: start, length: cursor - start)),
                  !current.access.queryOnly || SearchTransaction.accepts(suffix),
                  current.access.layoutOnly || !self.effectiveAutomatic(.substitution) || !self.substitutionPlanner.protectsPartial(suffix),
                  let edit = self.automaticPlanner.partialWord(suffix, start: start, cursor: cursor,
                    source: source, lexicon: self.userLexicon, exclusions: self.exclusions(in: source),
                    undone: self.protectedRange(in: current)) else { return }
            guard self.editor.language == source else { return }
            let correction = current.access.systemSearch && EditorAccess.spotlight(current.bundleID) &&
                self.effectiveAutomatic(.capitalization) ? self.capitalizationPlanner.queryStart(edit,
                    lexicon: self.userLexicon, exclusions: self.exclusions(in: .english).union(self.exclusions(in: .russian))) : edit
            self.apply(correction, in: current, automatic: true, early: true)
        }
    }

    public func disable() {
        wordFeedback.reset()
        // Runtime cleanup (quit / hotkey failure) is not a user's choice.
        // setEnabled(false) persists an explicit master toggle separately.
        let wasSuspending = suspendingFeatures
        suspendingFeatures = true
        defer { suspendingFeatures = wasSuspending }
        recordingShortcut = false
        setCaseEnabled(false)
        setTranslationEnabled(false)
        substitutionEnabled = false
        firstLetterTap?.stop()
        firstLetterTap = nil
        firstLetterInputReady = false
        capitalizationEnabled = false
        spellingEnabled = false
        spellingMessage = ""
        stopAutomatic()
        hotKeys?.clean()
        hotKeys = nil
        if let activationToken { NSWorkspace.shared.notificationCenter.removeObserver(activationToken) }
        activationToken = nil
        clearUndo()
        enabled = false
        message = "Ручной режим выключен."
    }

    private func clearUndo() {
        expiry?.cancel()
        expiry = nil
        recent = nil
    }

    private func convert() {
        cancelTranslation()
        clearBoundary()
        clearUndo()
        guard enabled, appAllows(.manualLayout), let context = focusedContext() else { return reject("Нет доступного безопасного текстового поля.") }
        let selection = context.selection
        let edit: ManualEdit?
        if selection.length > 0, selection.length <= ManualEditPlanner.maxSelection,
           let text = string(in: context.field, span: selection) {
            edit = planner.selected(text, span: selection)
        } else if selection.length == 0, selection.location > 0 {
            let start = max(0, selection.location - ManualEditPlanner.lookBehind)
            let span = TextSpan(location: start, length: selection.location - start)
            if let suffix = string(in: context.field, span: span) {
                edit = planner.preceding(suffix, start: start, cursor: selection.location)
            } else { edit = nil }
        } else { edit = nil }

        guard let edit else { return reject("Нечего исправлять или текст не поддерживается.") }
        apply(edit, in: context, automatic: false)
    }

    private func protectedRange(in context: Context) -> TextSpan? {
        guard let undoneRange else { return nil }
        let distance = context.selection.location - undoneRange.span.location
        guard undoneRange.expires > Date(), undoneRange.context.pid == context.pid,
              CFEqual(undoneRange.context.field, context.field),
              (0...ManualEditPlanner.lookBehind).contains(distance) else {
            self.undoneRange = nil
            return nil
        }
        return undoneRange.span
    }

    private func apply(_ edit: ManualEdit, in context: Context, automatic: Bool, changeLayout: Bool = true, spelling: Bool = false, capitalization: Bool = false, substitution: Bool = false, translation: Bool = false, caseChange: Bool = false, early: Bool = false) {
        let readLimit = translation ? TranslationEditPlanner.maxResult : (caseChange ? CaseEditPlanner.maxResult : ManualEditPlanner.maxSelection)
        let selection = context.selection
        let feature: AppFeature? = automatic ? (substitution ? .substitution : capitalization ? .capitalization : spelling ? .spelling : early ? .early : .layout) : nil
        if let feature {
            guard effectiveAutomatic(feature), allowedAutomaticContext() else { return }
        } else {
            guard appAllows(translation ? .translation : caseChange ? .caseChange : .manualLayout) else { return }
        }
        // No change if focus, selection or exact text changed during planning.
        guard sameFocus(context, selection: selection),
              string(in: context.field, span: edit.span, limit: readLimit) == edit.original else {
            if automatic {
                lastIssue = "Перед записью изменились поле, выделение или текст"
                automaticStatus = lastIssue
            } else { reject("Контекст изменился. Исправление отменено.") }
            return
        }
        // A single transaction owns selection, replacement and caret repair.
        let after = selection.length > 0 && !context.access.systemSearch
            ? edit.replacementSpan
            : TextSpan(location: selection.location + edit.replacementSpan.length - edit.span.length, length: 0)
        let tokenEdit = !translation && !substitution && !caseChange
        lastWriteStatus = ""
        let result = replace(in: context, span: edit.span, expected: edit.original,
                             with: edit.replacement, startingSelection: selection, finalSelection: after,
                             tokenEdit: tokenEdit, limit: readLimit)
        guard result == .applied else {
            if automatic { automaticStatus = lastWriteStatus.isEmpty
                ? "Редактор не подтвердил замену. Режимы сохранены."
                : lastWriteStatus
                lastIssue = automaticStatus
            }
            if result == .unsupported || result == .unconfirmed {
                message = "Редактор не подтвердил безопасную замену."
            }
            if !automatic { reject("Приложение не поддерживает безопасную замену.") }
            return
        }
        if automatic {
            confirmedEdits &+= 1
            automaticStatus = "Последняя замена подтверждена"
            lastIssue = ""
        }
        if spelling { spellingStatistics.applied += 1 }
        spellingBoundary = nil
        clearUndo()
        recent = Undo(context: context, edit: edit, expectedSelection: after,
                      expires: Date().addingTimeInterval(10),
                      sourceChange: changeLayout ? editor.select(edit.target) : nil, automatic: automatic,
                      learnedLanguage: spelling || capitalization || substitution ? edit.target : edit.target.opposite,
                      tokenEdit: tokenEdit, learnFromUndo: !context.access.layoutOnly && !capitalization && !substitution && !translation && !caseChange, readLimit: readLimit)
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { self?.clearUndo() }
        }
        message = caseChange ? "Регистр выделения изменён. Отмена: \(shortcutText(.undo)) (10 секунд)." : translation ? "Выделенный текст переведён. Отмена: \(shortcutText(.undo)) (10 секунд)." : automatic
            ? "Автоматически исправлено слово. Отмена: \(shortcutText(.undo)) (10 секунд)."
            : "Раскладка текста исправлена. Отмена: \(shortcutText(.undo)) (10 секунд)."
        if automatic {
            if claimWordFeedback(pid: context.pid, field: context.field, span: edit.replacementSpan) {
                successfulFeedback()
            }
        } else { signalSuccessfulEdit() }
    }

    func undo() {
        cancelTranslation()
        clearBoundary()
        earlyTask?.cancel()
        guard enabled, let record = recent, record.expires > Date() else {
            clearUndo(); return reject("Нет недавнего исправления.")
        }
        clearUndo()
        guard sameFocus(record.context, selection: record.expectedSelection),
              string(in: record.context.field, span: record.edit.replacementSpan, limit: record.readLimit) == record.edit.replacement else {
            return reject("Текст или позиция изменились. Отмена недоступна.")
        }
        let result = replace(in: record.context, span: record.edit.replacementSpan,
                             expected: record.edit.replacement, with: record.edit.original,
                             startingSelection: record.expectedSelection, finalSelection: record.context.selection,
                             tokenEdit: record.tokenEdit, limit: record.readLimit)
        guard result == .applied else {
            return reject("Не удалось безопасно отменить исправление.")
        }
        if let change = record.sourceChange { editor.restore(change) }
        if record.automatic, sameField(record.context),
           string(in: record.context.field, span: record.edit.span) == record.edit.original {
            undoneRange = (record.context, record.edit.span, Date().addingTimeInterval(10))
            if record.learnFromUndo {
                learned.record(original: record.edit.original, source: record.learnedLanguage)
                learnedCount = learned.count
            }
        }
        message = "Исправление отменено."
        signalSuccessfulEdit()
    }

    private func reject(_ reason: String) {
        message = reason
        NSSound.beep()
    }

    @Published public private(set) var browserTestStatus = "Тест поля: откройте нужное поле ввода в течение 8 секунд."
    private var browserTestTask: Task<Void, Never>?

    /// Explicit one-shot diagnostic on the synthetic test word only.
    /// No history, page content, clipboard, or hidden input capture.
    public func testBrowserSearch() {
        guard !isPaused else { return }
        browserTestTask?.cancel()
        browserTestStatus = "Через 8 секунд проверю возможности активного поля."
        browserTestTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, let self else { return }
            self.runBrowserSearchTest()
        }
    }

    private func runBrowserSearchTest() {
        guard AXIsProcessTrusted() else { browserTestStatus = "Тест: AX недоступен."; return }
        guard !IsSecureEventInputEnabled() else { browserTestStatus = "Тест: Secure Input активен."; return }
        let systemReport = (editor as? MacEditorEnvironment)?.systemFocusReport() ?? ""
        guard let app = editor.front, app.pid != ProcessInfo.processInfo.processIdentifier,
              appPolicy.permitsAny(in: app.bundle) else { browserTestStatus = "Тест фокуса:\n" + systemReport; return }
        let bundle = app.bundle
        let browserIsFront = EditorAccess.nativeBrowser(bundle)
        guard let field = editor.focused(app.pid, timeout: 0.15) else {
            browserTestStatus = "Тест: поле не найдено (\(bundle)).\n" + systemReport; return
        }
        let position = range(on: field)
        let count = characterCount(on: field)
        let length = position.map { "\($0.location):\($0.length)" } ?? "?"
        let report = AccessibleEditor.report(field, bundleID: bundle, compatibility: appPolicy.compatibility(in: bundle))
            + "; caret=\(length), count=\(count.map(String.init) ?? "?")"
        guard browserIsFront else { browserTestStatus = "Тест (только возможности): " + report + "\n" + systemReport; return }
        guard let context = focusedContext(automatic: true), CFEqual(context.field, field),
              context.access.browserSearch else { browserTestStatus = "Тест: " + report; return }
        guard context.selection.length == 0, context.selection.location == 5,
              characterCount(on: field) == 5,
              let query = string(in: field, span: .init(location: 0, length: 5)),
              query == "туув " || query == "туув\u{00a0}" else {
            browserTestStatus = "Тест: " + report + "; ожидается ровно «туув » и курсор в конце."; return
        }
        guard let edit = automaticPlanner.completedWord("туув ", start: 0, cursor: 5, source: .russian,
            lexicon: userLexicon, exclusions: exclusions(in: .russian)), edit.replacement == "need" else {
            browserTestStatus = "Тест: планировщик не предложил need."; return
        }
        let outcome = replace(in: context, span: edit.span, expected: edit.original, with: edit.replacement,
            startingSelection: context.selection, finalSelection: context.selection, tokenEdit: true, limit: 80)
        browserTestStatus = "Тест: " + report + "; " + (outcome == .applied ? "замена подтверждена." : "замена не подтверждена.")
    }

    private func focusedContext(automatic: Bool = false, anchorOnly: Bool = false) -> Context? {
        guard !isPaused, editor.trusted, !editor.secure, let app = editor.front,
              app.pid != ProcessInfo.processInfo.processIdentifier, appPolicy.permitsAny(in: app.bundle),
              !automatic || allowedAutomaticContext() else { return nil }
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
        return Context(pid: app.pid, bundleID: bundle, automatic: automatic,
                       field: field, access: access, selection: selection)
    }

    private func sameField(_ context: Context) -> Bool {
        guard let current = focusedContext(automatic: context.automatic) else { return false }
        return current.pid == context.pid && current.bundleID == context.bundleID && current.access == context.access && CFEqual(current.field, context.field)
    }

    private func sameFocus(_ context: Context, selection: TextSpan) -> Bool {
        guard let current = focusedContext(automatic: context.automatic, anchorOnly: context.access.systemSearch && selection.length > 0) else { return false }
        return current.pid == context.pid && current.bundleID == context.bundleID && current.access == context.access && CFEqual(current.field, context.field) && current.selection == selection
    }

    private func sameApplication(_ context: Context) -> Bool {
        guard editor.trusted, !editor.secure, let app = editor.front else { return false }
        return app.pid == context.pid && app.bundle == context.bundleID
    }

    private func sameFocusedElement(_ context: Context) -> Bool {
        guard sameApplication(context),
              let element = editor.focused(context.pid, timeout: 0.04) else { return false }
        return CFEqual(element, context.field)
    }

    private func characterCount(on field: AXUIElement) -> Int? {
        guard !editor.secure else { return nil }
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

    private func replace(in context: Context, span: TextSpan, expected: String, with text: String,
                         startingSelection: TextSpan, finalSelection: TextSpan,
                         tokenEdit: Bool, limit: Int) -> SelectionTransaction.Outcome {
        // Remote accessibility trees may acknowledge an edit before updating.
        // Wait only on a stale observation. Never send the replacement twice.
        // The original 55 ms included all synchronous AX metadata reads:
        // slow web renderers could exhaust it before the actual write.
        // Each phase has its own bounded five observations in the core.
        let started = ProcessInfo.processInfo.systemUptime
        func quiet() -> Bool {
            guard context.access.remote || context.access.plainValue || context.access.verifiedKeyboardSuffix || context.access.systemFilename else { return true }
            return editor.quiet(since: started)
        }
        let webQuery = context.access.inWebArea && context.access.canWriteQuery
        let deadline = Date().addingTimeInterval(context.access.verifiedKeyboardSuffix || context.access.plainValue || webQuery ? 0.45 : 0.175)
        let settle: ((Int) -> Bool)? = context.access.delayed ? { milliseconds in
            guard self.sameApplication(context), Date() < deadline else { return false }
            Thread.sleep(forTimeInterval: Double(milliseconds) / 1000)
            return self.sameApplication(context) && Date() < deadline
        } : nil
        let search = context.access.canWriteQuery
        if context.access.systemSearch && context.automatic && tokenEdit && startingSelection.length > 0,
           let settle {
            var issued = false
            let outcome = SearchTransaction.completePrefix(original: expected, replacement: text,
                selection: startingSelection, editSpan: span,
                focused: { self.sameFocusedElement(context) && self.editor.pointerQuiet(since: started) },
                count: { self.characterCount(on: context.field) }, selected: { self.range(on: context.field) },
                text: { self.string(in: context.field, span: $0, limit: SearchTransaction.limit) },
                write: { value in
                    guard quiet(), self.sameFocus(context, selection: startingSelection), quiet() else { return }
                    issued = true
                    _ = self.editor.write(kAXValueAttribute, on: context.field, value: value as CFString)
                }, collapse: { caret in
                    guard issued, quiet(), self.sameFocusedElement(context), quiet() else { return }
                    _ = self.setRange(caret, on: context.field)
                }, settle: settle)
            return issued ? outcome : .unchanged
        }
        let plain = context.access.plainValue && startingSelection.location <= ManualEditPlanner.lookBehind
        if context.automatic, tokenEdit, search || plain, startingSelection.length == 0,
           span.length == expected.utf16.count, let settle {
            let maximum = search ? SearchTransaction.limit : ManualEditPlanner.lookBehind
            // No range selection and no keystrokes. If any observation changes,
            // abandon the operation, including when the renderer is still busy.
            var issued = false
            let result = SearchTransaction.run(original: expected, replacement: text, caret: startingSelection,
                editSpan: span, field: search ? .search : .plain, repairStartReset: webQuery || context.access.systemSearch,
                focused: { self.sameFocusedElement(context) },
                count: { self.characterCount(on: context.field) },
                selection: { self.range(on: context.field) },
                text: { self.string(in: context.field, span: $0, limit: maximum) },
                write: { value in
                    guard self.sameFocus(context, selection: startingSelection),
                          let before = self.string(in: context.field, span: .init(location: 0, length: startingSelection.location),
                                                  limit: maximum),
                          (before as NSString).replacingCharacters(in: NSRange(location: span.location, length: span.length), with: text) == value,
                          (before as NSString).substring(with: NSRange(location: span.location, length: span.length)) == expected,
                          self.sameFocusedElement(context),
                          self.range(on: context.field) == startingSelection,
                          self.characterCount(on: context.field) == startingSelection.location,
                          quiet() else { return }
                    issued = true
                    _ = self.editor.write(kAXValueAttribute, on: context.field, value: value as CFString)
                }, collapse: { caret in
                    // No second text write, no simulated keystroke. Restore
                    // only if focus and the absence of user input are still confirmed.
                    guard issued, quiet(), self.sameFocusedElement(context), quiet() else { return }
                    _ = self.setRange(caret, on: context.field)
                }, settle: settle)
            if result != .applied || !issued {
                lastWriteStatus = issued ? "Редактор не подтвердил текст и курсор после обновления." :
                    "Поле или курсор изменились до записи. Операция пропущена."
            }
            return issued ? result : .unchanged
        }
        // A remote editor may advertise AXSelectedText and reject the setter.
        // Use the ordinary *keyboard* selection of a verified suffix in that
        // case, with independent count/caret/context checks before delivery.
        // Do not retype over an AX selection, or fall back after an uncertain write.
        if context.automatic, tokenEdit, context.access.verifiedKeyboardSuffix,
           editor.keyboardEditingAvailable, let settle {
            var ownedSpan = span
            var old = expected
            var new = text
            if let boundary = SelectionTransaction.includingBoundary(span: span, original: expected,
                replacement: text, caret: startingSelection, limit: 40,
                read: { self.string(in: context.field, span: $0, limit: 40) }) {
                ownedSpan = boundary.span; old = boundary.original; new = boundary.replacement
            }
            if VerifiedKeyboardSuffix.eligible(old: old, new: new, span: ownedSpan, caret: startingSelection),
               finalSelection == TextSpan(location: ownedSpan.location + new.utf16.count, length: 0) {
                var stage = VerifiedKeyboardSuffix.Stage.initial
                let result = VerifiedKeyboardSuffix.run(old: old, new: new, span: ownedSpan,
                    caret: startingSelection, focused: { self.sameFocusedElement(context) && self.editor.pointerQuiet(since: started) },
                    count: { self.characterCount(on: context.field) }, selection: { self.range(on: context.field) },
                    read: { self.string(in: context.field, span: $0, limit: 64) },
                    select: { quiet() && self.editor.keyboardSelectSuffix(ownedSpan.length, pid: context.pid) },
                    replace: { self.editor.keyboardReplaceSelection(new, pid: context.pid) },
                    collapse: { self.editor.keyboardCollapseRight(pid: context.pid) }, settle: settle, trace: { stage = $0 })
                if result != .applied {
                    lastWriteStatus = switch stage {
                    case .initial: "Клавиатурный маршрут: курсор или длина поля не подтверждены"
                    case .text: "Клавиатурный маршрут: исходный текст не подтверждён"
                    case .selecting: "Клавиатурный маршрут: ввод изменился до выделения"
                    case .selectionRejected: "Клавиатурный маршрут: редактор не подтвердил выделение"
                    case .writing, .writeRejected: "Клавиатурный маршрут: редактор не подтвердил посимвольную запись"
                    case .confirmed: "Клавиатурный маршрут: каретка не подтверждена"
                    }
                }
                return result
            }
        }
        // Never create a temporary word selection during live search typing.
        if context.automatic && context.access.browserSearch {
            lastWriteStatus = "Редактор не поддерживает безопасную запись поискового запроса."
            return .unsupported
        }
        let preferred = routePreference.flatMap {
            $0.pid == context.pid && CFEqual($0.field, context.field) ? $0.route : nil
        }
        let canPost = !context.access.remote && editor is MacEditorEnvironment && CGPreflightPostEventAccess()
        guard let route = context.access.write(original: expected, replacement: text, tokenEdit: tokenEdit,
                    preferred: preferred, canPostUnicode: canPost) else {
            lastWriteStatus = "Нет поддерживаемого способа записи. Режимы сохранены."
            return .unsupported
        }
        var ownedSpan = span
        var ownedOriginal = expected
        var ownedReplacement = text
        // The delimiter was already typed by the user. For a boundary edit
        // include that exact delimiter in the single replacement, for both
        // supported routes and all editors. This naturally preserves the caret.
        if tokenEdit, let boundary = SelectionTransaction.includingBoundary(
            span: span, original: expected, replacement: text, caret: startingSelection,
            limit: limit, read: { self.string(in: context.field, span: $0, limit: limit) }) {
            ownedSpan = boundary.span
            ownedOriginal = boundary.original
            ownedReplacement = boundary.replacement
        } else if !context.automatic, route == .selection, context.bundleID == "com.openai.codex", startingSelection.length == 0,
           startingSelection.location >= span.location + span.length,
           startingSelection.location - span.location <= ManualEditPlanner.lookBehind {
            let suffixSpan = TextSpan(location: span.location, length: startingSelection.location - span.location)
            if let suffix = string(in: context.field, span: suffixSpan, limit: limit),
               suffix.hasPrefix(expected) {
                let tail = String(suffix.dropFirst(expected.count))
                if (text + tail).utf16.count <= limit {
                    ownedSpan = suffixSpan
                    ownedOriginal = suffix
                    ownedReplacement = text + tail
                }
            }
        }
        let strict = context.access.remote || context.access.systemFilename
        let count = strict ? characterCount(on: context.field) : nil
        if strict {
            // Finder leaves the filename extension to the right of the
            // caret. Validate the complete field length, but replace only
            // the already verified selected range in its editable name.
            guard let count, !context.automatic || count == startingSelection.location ||
                  (context.access.systemFilename && startingSelection.length == 0 && count >= startingSelection.location) else {
                lastWriteStatus = "Длина поля AX не подтверждена или курсор не в конце"
                return .unsupported
            }
        }
        var stage: SelectionTransaction.Stage?
        var dispatch: AXError?
        let outcome = SelectionTransaction.run(originalSelection: startingSelection, editSpan: ownedSpan,
            original: ownedOriginal, replacement: ownedReplacement, finalSelection: finalSelection,
            focused: { self.sameFocusedElement(context) },
            sameApplication: { self.sameApplication(context) },
            selection: { self.range(on: context.field) },
            text: { self.string(in: context.field, span: $0, limit: limit) },
            select: { range in
                guard self.sameFocusedElement(context) else { return false }
                if strict && !quiet() {
                    // A fast next key can arrive after selection. Never write
                    // then. Release only our unchanged, still-owned selection.
                    guard range == startingSelection, range.length == 0,
                          self.editor.pointerQuiet(since: started),
                          self.sameFocus(context, selection: ownedSpan),
                          self.characterCount(on: context.field) == count,
                          self.string(in: context.field, span: ownedSpan, limit: limit) == ownedOriginal,
                          self.copy(kAXSelectedTextAttribute, from: context.field) as? String == ownedOriginal,
                          self.range(on: context.field) == ownedSpan,
                          self.sameFocusedElement(context) else { return false }
                }
                return self.setRange(range, on: context.field)
            },
            replace: { value in
                // Re-evaluate the protection flags, not just the AX object identity.
                guard self.sameFocus(context, selection: ownedSpan),
                      self.string(in: context.field, span: ownedSpan, limit: limit) == ownedOriginal else { return false }
                switch route {
                case .selection:
                    guard self.sameFocusedElement(context) else { return false }
                    if strict {
                        guard self.characterCount(on: context.field) == count,
                              self.range(on: context.field) == ownedSpan,
                              self.copy(kAXSelectedTextAttribute, from: context.field) as? String == ownedOriginal,
                              self.sameFocusedElement(context), quiet() else { return false }
                    }
                    dispatch = self.editor.write(kAXSelectedTextAttribute, on: context.field, value: value as CFString)
                    return dispatch == .success
                case .unicode:
                    guard self.insertToken(value, into: context, selected: ownedSpan) else { return false }
                    dispatch = .success
                    return true
                }
            },
            settle: settle, trace: { stage = $0 },
            documentLength: count,
            currentLength: { self.characterCount(on: context.field) },
            selectedText: {
                guard self.sameFocusedElement(context), self.range(on: context.field) == ownedSpan else { return nil }
                return self.copy(kAXSelectedTextAttribute, from: context.field) as? String
            }, mayHaveWritten: {
                dispatch != nil && dispatch != .attributeUnsupported && dispatch != .notImplemented
            })
        // A verified unchanged field and restored caret permit the other route
        // on a later word, never a second write on this operation.
        if !strict && dispatch != nil && stage == .writeRejectedRestored {
            let alternative: EditorAccess.Write = route == .selection ? .unicode : .selection
            if context.access.write(original: expected, replacement: text, tokenEdit: tokenEdit,
                    preferred: alternative, canPostUnicode: canPost) == alternative {
                routePreference = (context.pid, context.field, alternative)
                lastWriteStatus = "Редактор отклонил запись; следующий ввод другим способом."
            }
        } else if !strict && outcome == .applied {
            routePreference = (context.pid, context.field, route)
        }
        if lastWriteStatus.isEmpty && outcome != .applied {
            switch stage {
            case .selectionUnconfirmed: lastWriteStatus = "Редактор не подтвердил выделение. Режимы сохранены."
            case .prewriteMismatch, .initialMismatch: lastWriteStatus = "Позиция изменилась до записи. Операция пропущена."
            case .caretUnconfirmed: lastWriteStatus = "Запись произошла; позиция курсора не подтверждена."
            case .writeRejectedRestored:
                if dispatch == nil {
                    lastWriteStatus = "Запись отменена до вызова AX. Курсор восстановлен."
                } else if dispatch == .success {
                    lastWriteStatus = "Редактор принял команду, текст не изменился. Курсор восстановлен."
                } else {
                    lastWriteStatus = "Редактор вернул ошибку AX. Курсор восстановлен."
                }
            default: lastWriteStatus = "Редактор не подтвердил запись. Режимы сохранены."
            }
        }
        return outcome
    }

    private func copy(_ attribute: String, from element: AXUIElement) -> CFTypeRef? {
        editor.attribute(attribute, on: element)
    }

    /// One PID-targeted Unicode insertion over an already verified selection.
    /// No pasteboard, deletion sequence, global post or permission prompt.
    private func insertToken(_ text: String, into context: Context, selected: TextSpan) -> Bool {
        guard !context.access.remote, selected.length > 0, let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else { return false }
        let units = Array(text.utf16)
        for event in [down, up] {
            event.flags = []
            event.setIntegerValueField(.eventSourceUserData, value: WordBoundaryMonitor.ownEvent)
            event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        }
        guard sameFocusedElement(context), range(on: context.field) == selected,
              sameApplication(context) else { return false }
        down.postToPid(context.pid)
        up.postToPid(context.pid)
        return true
    }

    private func range(on element: AXUIElement) -> TextSpan? {
        guard let data = copy(kAXSelectedTextRangeAttribute, from: element),
              CFGetTypeID(data) == AXValueGetTypeID() else { return nil }
        var result = CFRange()
        let value = data as! AXValue
        guard AXValueGetType(value) == .cfRange, AXValueGetValue(value, .cfRange, &result),
              result.location >= 0, result.length >= 0, result.location <= Int.max - result.length else { return nil }
        return TextSpan(location: result.location, length: result.length)
    }

    private func axRange(_ span: TextSpan) -> AXValue? {
        var value = CFRange(location: span.location, length: span.length)
        return AXValueCreate(.cfRange, &value)
    }

    private func setRange(_ span: TextSpan, on element: AXUIElement) -> Bool {
        guard let value = axRange(span) else { return false }
        return editor.write(kAXSelectedTextRangeAttribute, on: element, value: value) == .success
    }

    private func systemQueryAllowsRange(_ query: String, span: TextSpan, field: AXUIElement) -> Bool {
        guard let selection = range(on: field), selection.location <= query.utf16.count,
              selection.length == query.utf16.count - selection.location,
              span.location >= 0, span.length <= selection.location - span.location else { return false }
        // Exclude the selected suggestion; it may be a path or a filename.
        return SearchTransaction.accepts((query as NSString).substring(to: selection.location))
    }

    private func string(in element: AXUIElement, span: TextSpan, limit: Int = ManualEditPlanner.maxSelection) -> String? {
        guard !editor.secure, let value = axRange(span) else { return nil }
        var unsupported = false
        func parameterized(_ attribute: String) -> CFTypeRef? {
            var response: CFTypeRef?
            guard !editor.secure else { return nil }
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
                  " \u{00a0}.,!?;:'-".unicodeScalars.contains($0)
              }), !editor.secure else { return nil }
        return (query as NSString).substring(with: NSRange(location: span.location, length: span.length))
    }
}
