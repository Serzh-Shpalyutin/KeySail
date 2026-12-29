import AppKit
import ApplicationServices
import KeySailCore

/// Explicit, replaceable one-shot. The user switches focus during the delay.
/// Only the exact synthetic query can reach the normal verified executor.
@MainActor
final class DiagnosticsService {
    private let delay: Duration
    private var pending: Task<Void, Never>?
    private var report: ((String) -> Void)?

    init(delay: Duration) { self.delay = delay }

    /// Interactive preview operates only on the test field provided by the user.
    func previewAutomatic(_ word: String, source: InputLanguage, coordinator: CorrectionCoordinator) -> String? {
        let suffix = word + " "
        return coordinator.automaticPlanner.completedWord(
            suffix, start: 0, cursor: suffix.utf16.count,
            source: source, lexicon: coordinator.userLexicon, exclusions: coordinator.exclusions(in: source),
            contextExclusions: coordinator.exclusions(in: source.opposite))?.replacement
    }

    /// User-entered test phrases only. Never read or edit the foreground app.
    func previewSpelling(_ phrase: String, coordinator: CorrectionCoordinator) -> String? {
        let text = phrase.trimmingCharacters(in: .whitespacesAndNewlines) + " "
        let cursor = text.utf16.count
        guard cursor <= ManualEditPlanner.lookBehind else { return nil }
        for language in InputLanguage.allCases {
            let excluded = coordinator.exclusions(in: language)
            let edit =
                coordinator.spellingPlanner.completedWord(
                    text, start: 0, cursor: cursor, source: language,
                    lexicon: coordinator.userLexicon, exclusions: excluded)
                ?? coordinator.spellingPlanner.previousWord(
                    text, start: 0, cursor: cursor, boundary: 0...cursor,
                    source: language, lexicon: coordinator.userLexicon, exclusions: excluded)
            if let edit {
                return (String(text.dropLast()) as NSString).replacingCharacters(
                    in: NSRange(location: edit.span.location, length: edit.span.length), with: edit.replacement)
            }
        }
        return nil
    }

    func schedule(executor: EditExecutor, coordinator: CorrectionCoordinator, report: @escaping (String) -> Void) {
        pending?.cancel()
        self.report = report
        report("Через 8 секунд проверю возможности активного поля.")
        pending = Task { [weak self, delay] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard !Task.isCancelled, let self else { return }
            self.pending = nil
            self.report = nil
            report(self.inspect(executor: executor, coordinator: coordinator))
        }
    }

    func cancel() {
        pending?.cancel()
        pending = nil
        report?("Проверка поля отменена.")
        report = nil
    }

    isolated deinit { pending?.cancel() }

    private func inspect(executor: EditExecutor, coordinator: CorrectionCoordinator) -> String {
        let session = executor.session
        let editor = session.editor
        guard editor.trusted else { return "Тест: AX недоступен." }
        guard !editor.secure else { return "Тест: Secure Input активен." }
        let systemReport = (editor as? MacEditorEnvironment)?.systemFocusReport() ?? ""
        guard let app = editor.front, app.pid != ProcessInfo.processInfo.processIdentifier,
            session.appPolicy.permitsAny(in: app.bundle)
        else { return "Тест фокуса:\n" + systemReport }
        let bundle = app.bundle
        let browserIsFront = EditorAccess.nativeBrowser(bundle)
        guard let field = editor.focused(app.pid, timeout: 0.15) else {
            return "Тест: поле не найдено (\(bundle)).\n" + systemReport
        }
        let mode = session.appPolicy.compatibility(in: bundle)
        let capabilities =
            editor is MacEditorEnvironment
            ? AccessibleEditor.report(field, bundleID: bundle, compatibility: mode) : bundle
        guard editor.trusted, !editor.secure,
            editor.access(field, bundleID: bundle, automatic: true, compatibility: mode) != nil
        else {
            return browserIsFront
                ? "Тест: " + capabilities + "\n" + systemReport
                : "Тест (только возможности): " + capabilities + "\n" + systemReport
        }
        let position = session.range(on: field)
        let count = session.characterCount(on: field)
        let length = position.map { "\($0.location):\($0.length)" } ?? "?"
        let report =
            capabilities
            + "; caret=\(length), count=\(count.map(String.init) ?? "?")"
        guard browserIsFront else { return "Тест (только возможности): " + report + "\n" + systemReport }
        guard let context = session.focusedContext(automatic: true), CFEqual(context.field, field),
            context.access.browserSearch
        else { return "Тест: " + report + "\n" + systemReport }
        guard context.selection.length == 0, context.selection.location == 5,
            session.characterCount(on: field) == 5,
            let query = session.string(in: field, span: .init(location: 0, length: 5)),
            query == "туув " || query == "туув\u{00a0}"
        else {
            return "Тест: " + report + "; ожидается ровно «туув » и курсор в конце."
        }
        guard
            let edit = coordinator.automaticPlanner.completedWord(
                "туув ", start: 0, cursor: 5, source: .russian,
                lexicon: coordinator.userLexicon, exclusions: coordinator.exclusions(in: .russian)),
            edit.replacement == "need"
        else {
            return "Тест: планировщик не предложил need."
        }
        let outcome = executor.replace(
            in: context, span: edit.span, expected: edit.original, with: edit.replacement,
            startingSelection: context.selection, finalSelection: context.selection, tokenEdit: true, limit: 80)
        return "Тест: " + report + "; " + (outcome == .applied ? "замена подтверждена." : "замена не подтверждена.")
    }
}
