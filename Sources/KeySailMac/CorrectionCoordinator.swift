import AppKit
import ApplicationServices
import KeySailCore

/// One pending boundary and one cancellable early observation. The facade
/// supplies live feature authorization and owns all user-visible diagnostics.
@MainActor
final class CorrectionCoordinator {
    enum Update {
        case received, status(String), issue(String), failure(String)
    }

    private let executor: EditExecutor
    private let undoManager: CorrectionUndoManager
    private let learned: LearnedExceptions
    private let running: () -> Bool
    private let effectiveAutomatic: (AppFeature) -> Bool
    private let report: (Update) -> Void
    private let apply: (ManualEdit, EditorContext, EditIntent) -> Void
    private var session: EditorSession { executor.session }
    private var editor: any EditorEnvironment { session.editor }
    private var pendingBoundary: PendingBoundary?
    private var boundaryTask: Task<Void, Never>?
    let automaticPlanner: AutomaticEditPlanner
    let spellingPlanner: SpellingPlanner
    private var spellingBoundary: SpellingBoundary?
    private var missedCapitalization: SpellingBoundary?
    private(set) var spellingStatistics = SpellingStatistics()
    private let capitalizationPlanner = CapitalizationPlanner()
    var substitutionPlanner = TextSubstitutionPlanner()
    private var earlyTask: Task<Void, Never>?
    var substitutionExclusions: Set<String> = []
    var vocabulary = UserVocabulary()

    // Keep only field identity and a possible Space position, never a token.
    private struct SpellingBoundary {
        let context: EditorContext
        let source: InputLanguage
        let time: Date
    }

    private struct PendingBoundary {
        let spelling: Bool
        let previous: ClosedRange<Int>?
        let missedCase: ClosedRange<Int>?
        let context: EditorContext
        let source: InputLanguage
        let time: Date
    }

    init(model: FrequencyLanguageModel?, executor: EditExecutor, undo: CorrectionUndoManager,
         learned: LearnedExceptions, running: @escaping () -> Bool,
         enabled: @escaping (AppFeature) -> Bool, report: @escaping (Update) -> Void,
         apply: @escaping (ManualEdit, EditorContext, EditIntent) -> Void) {
        automaticPlanner = AutomaticEditPlanner(model: model)
        spellingPlanner = SpellingPlanner(model: model)
        self.executor = executor
        undoManager = undo
        self.learned = learned
        self.running = running
        effectiveAutomatic = enabled
        self.report = report
        self.apply = apply
    }

    private func allowedAutomaticContext() -> Bool {
        AppFeature.automaticFeatures.contains(where: effectiveAutomatic)
    }

    func committed(_ intent: EditIntent) {
        if intent == .spelling { spellingStatistics.applied += 1 }
        spellingBoundary = nil
    }

    func cancelEarly() {
        earlyTask?.cancel()
        earlyTask = nil
    }

    var userLexicon: UserLexicon<SystemLexicon> {
        UserLexicon(base: SystemLexicon(), vocabulary: vocabulary)
    }

    func exclusions(in source: InputLanguage) -> Set<String> {
        learned.words(in: source).union(vocabulary.exceptions).union(effectiveAutomatic(.substitution) ? substitutionExclusions : [])
    }

    func clearBoundary(keepWitness: Bool = false, reached: Bool = false) {
        if !keepWitness {
            spellingBoundary = nil
            missedCapitalization = nil
        }
        if pendingBoundary?.spelling == true && !reached { spellingStatistics.missed += 1 }
        pendingBoundary = nil
        boundaryTask?.cancel()
        boundaryTask = nil
    }

    func handle(_ boundary: WordBoundaryMonitor.Boundary) {
        // A later physical key may already be queued in the renderer. Do
        // not publish a stale replacement over it, even if AX still lags.
        if case .letterBegan = boundary {
            earlyTask?.cancel()
            if pendingBoundary?.context.access.remote == true {
                report(.issue("Следующая буква пришла раньше подтверждения пробела"))
                if let pending = pendingBoundary, pending.context.access.plainValue,
                   effectiveAutomatic(.capitalization), session.sameFocusedElement(pending.context) {
                    missedCapitalization = SpellingBoundary(context: pending.context,
                        source: pending.source, time: pending.time)
                }
            } else if pendingBoundary != nil { attemptBoundary() }
            clearBoundary(keepWitness: true)
            return
        }
        if case .letterEnded = boundary, !effectiveAutomatic(.early) { return }
        if !editor.trusted {
            report(.status("Системный доступ временно недоступен. Режимы сохранены."))
            clearBoundary()
            earlyTask?.cancel()
            return
        }
        guard allowedAutomaticContext() else {
            if editor.secure { report(.status("macOS защищает ввод. Режимы сохранены.")) }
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
            guard let context = session.focusedContext(automatic: true, anchorOnly: true),
                  context.selection.length == 0 || (context.access.browserSearch &&
                    session.characterCount(on: context.field) == context.selection.location + context.selection.length) else {
                report(.failure("Поле или позиция курсора недоступны. Операция пропущена."))
                return
            }
            report(.received)
            undoManager.invalidateIfChanged(context)
            if let routePreference = executor.routePreference, routePreference.pid != context.pid || !CFEqual(routePreference.field, context.field) {
                self.executor.routePreference = nil
            }
            guard let source = editor.language else {
                report(.status("Текущая раскладка не распознана."))
                return
            }
            report(.status("Граница слова обнаружена"))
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
                    self?.report(.status("Редактор не подтвердил пробел. Операция пропущена."))
                    self?.report(.issue("Пробел или фокус AX не подтверждены вовремя"))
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
        guard running(), editor.trusted, allowedAutomaticContext(),
              Date().timeIntervalSince(pending.time) < 0.3,
              self.editor.language == pending.source else {
            clearBoundary(); return
        }
        guard let context = session.focusedContext(automatic: true) else {
            if pending.context.access.remote && session.sameFocusedElement(pending.context) { return }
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
        guard let rawSuffix = session.string(in: context.field, span: .init(location: start, length: cursor - start)) else {
            report(.failure("Редактор не подтвердил чтение диапазона. Операция пропущена."))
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
        plan(pending, context: context, start: start, cursor: cursor, rawSuffix: rawSuffix, suffix: suffix)
    }

    private func plan(_ pending: PendingBoundary, context: EditorContext, start: Int,
                      cursor: Int, rawSuffix: String, suffix: String) {
        let protected = undoManager.protectedRange(in: context)
        // Explicit rules win over inferred language, spelling and case;
        // never expand recursively or reinterpret a user-authored phrase.
        if !context.access.layoutOnly, effectiveAutomatic(.substitution), substitutionPlanner.matchingRule(suffix, start: start, cursor: cursor) != nil {
            spellingBoundary = nil
            if let edit = substitutionPlanner.completedWord(suffix, start: start, cursor: cursor,
                       source: pending.source, undone: protected) {
                apply(edit, context, .substitution)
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
            report(.status("Планировщик не предложил замену последнего слова"))
            return
        }
        let caseOnly = wordEdit == nil
        let atBoundary = BoundaryTiming.endsAtBoundary(edit.span, cursor: cursor, suffix: suffix)
        if atBoundary && spelling == nil { spellingBoundary = nil }
        if !atBoundary {
            // Revalidate the adjacent evidence as well as the edit itself.
            guard allowedAutomaticContext(), session.sameFocus(context, selection: context.selection),
                  session.string(in: context.field, span: .init(location: start, length: cursor - start)) == rawSuffix
            else { return }
        }
        guard self.editor.language == pending.source else { return }
        let intent: EditIntent = caseOnly ? .capitalization : spelling != nil ? .spelling :
            (atBoundary ? .layout : .previousLayout)
        apply(edit, context, intent)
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
                  let current = self.session.focusedContext(automatic: true, anchorOnly: true), current.pid == pid,
                  CFEqual(current.field, focus), current.selection.length == 0 || current.access.systemSearch else { return }
            let cursor = current.selection.location
            guard cursor > 0 else { return }
            let start = max(0, cursor - ManualEditPlanner.lookBehind)
            guard let suffix = self.session.string(in: current.field, span: .init(location: start, length: cursor - start)),
                  !current.access.queryOnly || SearchTransaction.accepts(suffix),
                  current.access.layoutOnly || !self.effectiveAutomatic(.substitution) || !self.substitutionPlanner.protectsPartial(suffix),
                  let edit = self.automaticPlanner.partialWord(suffix, start: start, cursor: cursor,
                    source: source, lexicon: self.userLexicon, exclusions: self.exclusions(in: source),
                    undone: self.undoManager.protectedRange(in: current)) else { return }
            guard self.editor.language == source else { return }
            let correction = current.access.systemSearch && EditorAccess.spotlight(current.bundleID) &&
                self.effectiveAutomatic(.capitalization) ? self.capitalizationPlanner.queryStart(edit,
                    lexicon: self.userLexicon, exclusions: self.exclusions(in: .english).union(self.exclusions(in: .russian))) : edit
            apply(correction, current, .early)
        }
    }
}
