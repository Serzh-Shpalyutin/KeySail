import AppKit
import ApplicationServices
import KeySailCore

/// Select exactly one write route, preserving its checks, timing and caret policy.
@MainActor
final class EditExecutor {
    let session: EditorSession
    private var editor: any EditorEnvironment { session.editor }
    init(session: EditorSession) { self.session = session }

    // Only the current field and the alternative write capability; never text.
    var routePreference: (pid: pid_t, field: AXUIElement, route: EditorAccess.Write)?
    private(set) var lastWriteStatus = ""

    func replace(in context: EditorContext, span: TextSpan, expected: String, with text: String,
                 startingSelection: TextSpan, finalSelection: TextSpan,
                 tokenEdit: Bool, limit: Int,
                 onCaretLoss: ((CaretRecovery) -> Void)? = nil) -> SelectionTransaction.Outcome {
        lastWriteStatus = ""

        let window = EditWindow(session: session, context: context)
        if let result = replaceValue(in: context, span: span, expected: expected, text: text,
                                     startingSelection: startingSelection, tokenEdit: tokenEdit, window: window) {
            return result
        }
        if let result = replaceKeyboardSuffix(in: context, span: span, expected: expected, text: text,
            startingSelection: startingSelection, finalSelection: finalSelection, tokenEdit: tokenEdit, window: window) {
            return result
        }
        return replaceSelection(in: context, span: span, expected: expected, text: text,
            startingSelection: startingSelection, finalSelection: finalSelection, tokenEdit: tokenEdit,
            limit: limit, window: window, onCaretLoss: onCaretLoss)
    }

    /// nil means ineligible before any operation. All outcomes, including
    /// unchanged and unsupported, terminate routing once a transaction starts.
    private func replaceValue(in context: EditorContext, span: TextSpan, expected: String, text: String,
                              startingSelection: TextSpan, tokenEdit: Bool,
                              window: EditWindow) -> SelectionTransaction.Outcome? {
        let webQuery = context.access.inWebArea && context.access.canWriteQuery
        let search = context.access.canWriteQuery
        if context.access.systemSearch && context.automatic && tokenEdit && startingSelection.length > 0,
           let settle = window.settle {
            var issued = false
            let outcome = SearchTransaction.completePrefix(original: expected, replacement: text,
                selection: startingSelection, editSpan: span,
                focused: { self.session.sameFocusedElement(context) && self.editor.pointerQuiet(since: window.started) },
                count: { self.session.characterCount(on: context.field) }, selected: { self.session.range(on: context.field) },
                text: { self.session.string(in: context.field, span: $0, limit: SearchTransaction.limit) },
                write: { value in
                    guard window.quiet(), self.session.sameFocus(context, selection: startingSelection), window.quiet() else { return }
                    issued = true
                    _ = self.session.write(kAXValueAttribute, on: context.field, value: value as CFString)
                }, collapse: { caret in
                    guard issued, window.quiet(), self.session.sameFocusedElement(context), window.quiet() else { return }
                    _ = self.session.setRange(caret, on: context.field)
                }, settle: settle)
            return issued ? outcome : .unchanged
        }
        let plain = context.access.plainValue && startingSelection.location <= ManualEditPlanner.lookBehind
        if context.automatic, tokenEdit, search || plain, startingSelection.length == 0,
           span.length == expected.utf16.count, let settle = window.settle {
            let maximum = search ? SearchTransaction.limit : ManualEditPlanner.lookBehind
            // No range selection and no keystrokes. If any observation changes,
            // abandon the operation, including when the renderer is still busy.
            var issued = false
            let result = SearchTransaction.run(original: expected, replacement: text, caret: startingSelection,
                editSpan: span, field: search ? .search : .plain, repairStartReset: webQuery || context.access.systemSearch,
                focused: { self.session.sameFocusedElement(context) },
                count: { self.session.characterCount(on: context.field) },
                selection: { self.session.range(on: context.field) },
                text: { self.session.string(in: context.field, span: $0, limit: maximum) },
                write: { value in
                    guard self.session.sameFocus(context, selection: startingSelection),
                          let before = self.session.string(in: context.field, span: .init(location: 0, length: startingSelection.location),
                                                  limit: maximum),
                          (before as NSString).replacingCharacters(in: NSRange(location: span.location, length: span.length), with: text) == value,
                          (before as NSString).substring(with: NSRange(location: span.location, length: span.length)) == expected,
                          self.session.sameFocusedElement(context),
                          self.session.range(on: context.field) == startingSelection,
                          self.session.characterCount(on: context.field) == startingSelection.location,
                          window.quiet() else { return }
                    issued = true
                    _ = self.session.write(kAXValueAttribute, on: context.field, value: value as CFString)
                }, collapse: { caret in
                    // No second text write, no simulated keystroke. Restore
                    // only if focus and the absence of user input are still confirmed.
                    guard issued, window.quiet(), self.session.sameFocusedElement(context), window.quiet() else { return }
                    _ = self.session.setRange(caret, on: context.field)
                }, settle: settle)
            if result != .applied || !issued {
                lastWriteStatus = issued ? "Редактор не подтвердил текст и курсор после обновления." :
                    "Поле или курсор изменились до записи. Операция пропущена."
            }
            return issued ? result : .unchanged
        }

        return nil
    }

    private func replaceKeyboardSuffix(in context: EditorContext, span: TextSpan, expected: String, text: String,
                                       startingSelection: TextSpan, finalSelection: TextSpan, tokenEdit: Bool,
                                       window: EditWindow) -> SelectionTransaction.Outcome? {
        // A remote editor may advertise AXSelectedText and reject the setter.
        // Use the ordinary *keyboard* selection of a verified suffix in that
        // case, with independent count/caret/context checks before delivery.
        // Do not retype over an AX selection, or fall back after an uncertain write.
        if context.automatic, tokenEdit, context.access.verifiedKeyboardSuffix,
           editor.keyboardEditingAvailable, let settle = window.settle {
            var ownedSpan = span
            var old = expected
            var new = text
            if let boundary = SelectionTransaction.includingBoundary(span: span, original: expected,
                replacement: text, caret: startingSelection, limit: 40,
                read: { self.session.string(in: context.field, span: $0, limit: 40) }) {
                ownedSpan = boundary.span; old = boundary.original; new = boundary.replacement
            }
            if VerifiedKeyboardSuffix.eligible(old: old, new: new, span: ownedSpan, caret: startingSelection),
               finalSelection == TextSpan(location: ownedSpan.location + new.utf16.count, length: 0) {
                var stage = VerifiedKeyboardSuffix.Stage.initial
                let result = VerifiedKeyboardSuffix.run(old: old, new: new, span: ownedSpan,
                    caret: startingSelection, focused: { self.session.sameFocusedElement(context) && self.editor.pointerQuiet(since: window.started) },
                    count: { self.session.characterCount(on: context.field) }, selection: { self.session.range(on: context.field) },
                    read: { self.session.string(in: context.field, span: $0, limit: 64) },
                    select: { window.quiet() && self.editor.keyboardSelectSuffix(ownedSpan.length, pid: context.pid) },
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

        return nil
    }

    private func replaceSelection(in context: EditorContext, span: TextSpan, expected: String, text: String,
                                  startingSelection: TextSpan, finalSelection: TextSpan, tokenEdit: Bool,
                                  limit: Int, window: EditWindow,
                                  onCaretLoss: ((CaretRecovery) -> Void)?) -> SelectionTransaction.Outcome {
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
            limit: limit, read: { self.session.string(in: context.field, span: $0, limit: limit) }) {
            ownedSpan = boundary.span
            ownedOriginal = boundary.original
            ownedReplacement = boundary.replacement
        } else if !context.automatic, route == .selection, context.bundleID == "com.openai.codex", startingSelection.length == 0,
           startingSelection.location >= span.location + span.length,
           startingSelection.location - span.location <= ManualEditPlanner.lookBehind {
            let suffixSpan = TextSpan(location: span.location, length: startingSelection.location - span.location)
            if let suffix = session.string(in: context.field, span: suffixSpan, limit: limit),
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
        let count = strict ? session.characterCount(on: context.field) : nil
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
            focused: { self.session.sameFocusedElement(context) },
            sameApplication: { self.session.sameApplication(context) },
            selection: { self.session.range(on: context.field) },
            text: { self.session.string(in: context.field, span: $0, limit: limit) },
            select: { range in
                guard self.session.sameFocusedElement(context) else { return false }
                if strict && !window.quiet() {
                    // A fast next key can arrive after selection. Never write
                    // then. Release only our unchanged, still-owned selection.
                    guard range == startingSelection, range.length == 0,
                          self.editor.pointerQuiet(since: window.started),
                          self.session.sameFocus(context, selection: ownedSpan),
                          self.session.characterCount(on: context.field) == count,
                          self.session.string(in: context.field, span: ownedSpan, limit: limit) == ownedOriginal,
                          self.session.copy(kAXSelectedTextAttribute, from: context.field) as? String == ownedOriginal,
                          self.session.range(on: context.field) == ownedSpan,
                          self.session.sameFocusedElement(context) else { return false }
                }
                return self.session.setRange(range, on: context.field)
            },
            replace: { value in
                // Re-evaluate the protection flags, not just the AX object identity.
                guard self.session.sameFocus(context, selection: ownedSpan),
                      self.session.string(in: context.field, span: ownedSpan, limit: limit) == ownedOriginal else { return false }
                switch route {
                case .selection:
                    guard self.session.sameFocusedElement(context) else { return false }
                    if strict {
                        guard self.session.characterCount(on: context.field) == count,
                              self.session.range(on: context.field) == ownedSpan,
                              self.session.copy(kAXSelectedTextAttribute, from: context.field) as? String == ownedOriginal,
                              self.session.sameFocusedElement(context), window.quiet() else { return false }
                    }
                    dispatch = self.session.write(kAXSelectedTextAttribute, on: context.field, value: value as CFString)
                    return dispatch == .success
                case .unicode:
                    guard self.insertToken(value, into: context, selected: ownedSpan) else { return false }
                    dispatch = .success
                    return true
                }
            },
            settle: window.settle, trace: { stage = $0 },
            documentLength: count,
            currentLength: { self.session.characterCount(on: context.field) },
            selectedText: {
                guard self.session.sameFocusedElement(context), self.session.range(on: context.field) == ownedSpan else { return nil }
                return self.session.copy(kAXSelectedTextAttribute, from: context.field) as? String
            }, mayHaveWritten: {
                dispatch != nil && dispatch != .attributeUnsupported && dispatch != .notImplemented
            })
        // Never infer success from the setter. Only an observed replacement
        // ending exactly at the expected caret can support explicit undo.
        if let onCaretLoss, stage == .caretUnconfirmed, dispatch == .success,
           startingSelection.length == 0, finalSelection.length == 0,
           ownedSpan.location + ownedSpan.length == startingSelection.location,
           (ownedSpan == span || context.automatic),
           ownedReplacement.hasPrefix(text), ownedReplacement.utf16.count - text.utf16.count <= 5,
           session.sameField(context), session.characterCount(on: context.field) == finalSelection.location,
           session.string(in: context.field, span: .init(location: ownedSpan.location,
               length: ownedReplacement.utf16.count), limit: limit) == ownedReplacement,
           session.sameFocusedElement(context), editor.quiet(since: window.started) {
            onCaretLoss(CaretRecovery(count: finalSelection.location,
                                      delimiter: String(ownedReplacement.dropFirst(text.count))))
        }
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

    /// One PID-targeted Unicode insertion over an already verified selection.
    /// No pasteboard, deletion sequence, global post or permission prompt.
    private func insertToken(_ text: String, into context: EditorContext, selected: TextSpan) -> Bool {
        guard !context.access.remote, selected.length > 0, let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else { return false }
        let units = Array(text.utf16)
        for event in [down, up] {
            event.flags = []
            event.setIntegerValueField(.eventSourceUserData, value: WordBoundaryMonitor.ownEvent)
            event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        }
        guard session.sameFocusedElement(context), session.range(on: context.field) == selected,
              session.sameApplication(context) else { return false }
        down.postToPid(context.pid)
        up.postToPid(context.pid)
        return true
    }
}
