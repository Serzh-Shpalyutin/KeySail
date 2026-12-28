import AppKit
import ApplicationServices
import KeySailCore

/// Own one global observer, one tap and at most one outstanding delivery
/// probe. A missing notification may reconnect, never replay a correction.
@MainActor
final class InputMonitor {
    private var monitor: WordBoundaryMonitor?
    private var tap: FirstLetterTap?
    private var probe: Task<Void, Never>?
    private var health = BoundaryHealth()

    var connected: Bool { monitor != nil }
    var readyForInitial: Bool { tap?.witnessOnly == false && tap?.active == true }

    func connect(_ receive: @escaping @MainActor (WordBoundaryMonitor.Boundary) -> Void) -> Bool {
        guard let next = WordBoundaryMonitor(onBoundary: receive) else { return false }
        monitor?.stop()
        monitor = next
        return true
    }

    func configureTap(capitalize: Bool, initial: @escaping (pid_t, String, UInt16) -> UInt16?,
                      witness: @escaping () -> Void, recovery: @escaping (Bool) -> Void) {
        if tap?.active == true, tap?.witnessOnly == !capitalize { return }
        stopTap()
        // Never request a new permission for the optional passive witness.
        guard capitalize || CGPreflightListenEventAccess() else { return }
        tap = FirstLetterTap(witnessOnly: !capitalize, initial: initial, spaceWitness: witness,
                             onRecovery: { active in if capitalize { recovery(active) } })
    }

    func resetInitial() { tap?.reset() }

    func observed() {
        probe?.cancel()
        probe = nil
        health.observed()
    }

    func witness(eligible: @escaping () -> Bool, reconnect: @escaping () -> Void) {
        guard eligible(), health.witness() else { return }
        probe = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self,
                  self.health.expired(stillEligible: eligible()) else { return }
            reconnect()
        }
    }

    func stopTap() {
        observed()
        tap?.stop()
        tap = nil
    }

    func stop() {
        stopTap()
        monitor?.stop()
        monitor = nil
    }
}
