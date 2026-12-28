import Foundation
import KeySailCore

/// Per-operation observation budget. The synchronous transactions still
/// own their selection until completion. Do not yield mid-selection without
/// first providing per-field serialization and revalidation on every resume.
@MainActor
struct EditWindow {
    let started: TimeInterval
    let settle: ((Int) -> Bool)?
    private let requiresQuiet: Bool
    private let editor: any EditorEnvironment

    static func budget(for access: EditorAccess) -> TimeInterval {
        let webQuery = access.inWebArea && access.canWriteQuery
        return access.verifiedKeyboardSuffix || access.plainValue || webQuery ? 0.45 : 0.175
    }

    init(session: EditorSession, context: EditorContext) {
        started = ProcessInfo.processInfo.systemUptime
        let access = context.access
        editor = session.editor
        requiresQuiet = access.remote || access.plainValue || access.verifiedKeyboardSuffix || access.systemFilename
        let deadline = Date().addingTimeInterval(Self.budget(for: access))
        settle = access.delayed ? { milliseconds in
            guard session.sameApplication(context), Date() < deadline else { return false }
            Thread.sleep(forTimeInterval: Double(milliseconds) / 1000)
            return session.sameApplication(context) && Date() < deadline
        } : nil
    }

    func quiet() -> Bool { !requiresQuiet || editor.quiet(since: started) }
}
