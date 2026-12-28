import AppKit
import ApplicationServices
import KeySailCore

/// Extra proof only for a confirmed suffix whose final caret was not confirmed.
/// Store its length and exact delimiter, never surrounding document text.
struct CaretRecovery {
    let count: Int
    let delimiter: String

    @MainActor
    func matches(_ edit: ManualEdit, in context: EditorContext, session: EditorSession) -> Bool {
        let span = TextSpan(location: edit.span.location, length: count - edit.span.location)
        return session.characterCount(on: context.field) == count &&
            session.string(in: context.field, span: span) == edit.replacement + delimiter
    }
}

@MainActor
final class CorrectionUndoManager {
    private var recent: Undo?
    private var undoneRange: (context: EditorContext, span: TextSpan, expires: Date)?
    private var expiry: Task<Void, Never>?
    private struct Undo {
        let context: EditorContext
        let edit: ManualEdit
        let expectedSelection: TextSpan
        let expires: Date
        let sourceChange: InputSourceController.Change?
        let recovery: CaretRecovery?
        let automatic: Bool
        let learnedLanguage: InputLanguage
        let tokenEdit: Bool
        let learnFromUndo: Bool
        let readLimit: Int
    }

    func clear() {
        expiry?.cancel()
        expiry = nil
        recent = nil
    }

    func protectedRange(in context: EditorContext) -> TextSpan? {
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

    func clearProtection() { undoneRange = nil }

    func invalidateIfChanged(_ context: EditorContext) {
        if let recent, recent.context.pid != context.pid || !CFEqual(recent.context.field, context.field) {
            clear()
        }
    }

    func save(_ edit: ManualEdit, in context: EditorContext, after: TextSpan, intent: EditIntent,
              sourceChange: InputSourceController.Change?, recovery: CaretRecovery? = nil) {
        clear()
        recent = Undo(context: context, edit: edit, expectedSelection: after,
                      expires: Date().addingTimeInterval(10),
                      sourceChange: sourceChange, recovery: recovery,
                      automatic: intent.feature.automatic,
                      learnedLanguage: intent.learnedLanguage(for: edit),
                      tokenEdit: intent.tokenEdit, learnFromUndo: recovery == nil && !context.access.layoutOnly && intent.learnsOnUndo,
                      readLimit: intent.readLimit)
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { self?.clear() }
        }
    }

    func undo(using executor: EditExecutor, learn: (String, InputLanguage) -> Void) -> String? {
        guard let record = recent, record.expires > Date() else {
            clear(); return "Нет недавнего исправления."
        }
        clear()
        let session = executor.session
        guard session.sameFocus(record.context, selection: record.expectedSelection),
              record.recovery?.matches(record.edit, in: record.context, session: session) ?? true,
              session.string(in: record.context.field, span: record.edit.replacementSpan, limit: record.readLimit) == record.edit.replacement else {
            return "Текст или позиция изменились. Отмена недоступна."
        }
        let result = executor.replace(in: record.context, span: record.edit.replacementSpan,
                             expected: record.edit.replacement, with: record.edit.original,
                             startingSelection: record.expectedSelection, finalSelection: record.context.selection,
                             tokenEdit: record.tokenEdit, limit: record.readLimit)
        guard result == .applied else {
            return "Не удалось безопасно отменить исправление."
        }
        if let change = record.sourceChange { session.editor.restore(change) }
        if record.automatic, session.sameField(record.context),
           session.string(in: record.context.field, span: record.edit.span) == record.edit.original {
            undoneRange = (record.context, record.edit.span, Date().addingTimeInterval(10))
            if record.learnFromUndo {
                learn(record.edit.original, record.learnedLanguage)
            }
        }
        return nil
    }
}
