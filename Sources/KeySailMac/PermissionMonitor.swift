import CoreGraphics
import Foundation

/// While functions are selected, poll only non-prompting permission flags.
/// No focus queries, tap creation or retries on an unchanged snapshot.
@MainActor
final class PermissionMonitor {
    struct Access: Equatable {
        let trusted: Bool
        let passive: Bool
    }

    private let interval: Duration
    private let listen: () -> Bool
    private var task: Task<Void, Never>?
    private(set) var previous: Access?

    init(interval: Duration = .seconds(2), listen: @escaping () -> Bool = { CGPreflightListenEventAccess() }) {
        self.interval = interval
        self.listen = listen
    }

    var passiveAllowed: Bool { listen() }

    func sample(trusted: Bool) -> Access {
        let current = Access(trusted: trusted, passive: trusted && listen())
        previous = current
        return current
    }

    func watch(editor: any EditorEnvironment, changed: @escaping () -> Void) {
        guard task == nil else { return }
        task = Task { [weak self, interval] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: interval) } catch { return }
                guard let self, !Task.isCancelled else { return }
                let trusted = editor.trusted
                if Access(trusted: trusted, passive: trusted && self.listen()) != self.previous {
                    changed()
                }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    isolated deinit { stop() }
}
