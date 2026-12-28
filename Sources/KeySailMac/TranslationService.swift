import Foundation
import KeySailCore

/// A late translation, even from a provider that ignores cancellation, must
/// never publish into a later request or into a changed editor.
@MainActor
final class TranslationService {
    enum Result {
        case ready(ManualEdit), stale, failed
    }

    let planner = TranslationEditPlanner()
    private var task: Task<Void, Never>?
    private var generation = UUID()

    func cancel() {
        generation = UUID()
        task?.cancel()
        task = nil
    }

    @discardableResult
    func start(original: String, source: InputLanguage, context: EditorContext, session: EditorSession,
               allowed: @escaping () -> Bool, perform: @escaping @MainActor () async throws -> String,
               completion: @escaping (Result) -> Void) -> Task<Void, Never> {
        cancel()
        let id = generation
        let work = Task { [weak self] in
            defer { if self?.generation == id { self?.task = nil } }
            guard !Task.isCancelled, self?.generation == id else { return }
            do {
                let translated = try await perform()
                guard !Task.isCancelled, let self, generation == id else { return }
                guard allowed(), session.sameFocus(context, selection: context.selection),
                      session.string(in: context.field, span: context.selection,
                                     limit: TranslationEditPlanner.maxSource) == original,
                      let edit = planner.edit(original: original, translated: translated,
                                              span: context.selection, source: source)
                else { completion(.stale); return }
                completion(.ready(edit))
            } catch {
                guard !Task.isCancelled, self?.generation == id else { return }
                completion(.failed)
            }
        }
        task = work
        return work
    }

    isolated deinit { task?.cancel() }
}
