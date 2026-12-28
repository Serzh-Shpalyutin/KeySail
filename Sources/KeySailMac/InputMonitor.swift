import AppKit
import ApplicationServices
import KeySailCore

@MainActor
protocol InputTap: AnyObject {
    var active: Bool { get }
    var witnessOnly: Bool { get }
    func reset()
    func stop()
}

extension FirstLetterTap: InputTap {}

/// Own one global observer, one tap and at most one outstanding delivery
/// probe. A missing notification may reconnect, never replay a correction.
@MainActor
final class InputMonitor {
    typealias Receive = @MainActor (WordBoundaryMonitor.Boundary) -> Void
    typealias Subscribe = (@escaping Receive) -> (() -> Void)?
    typealias MakeTap = (Bool, @escaping (pid_t, String, UInt16) -> UInt16?,
                         @escaping () -> Void, @escaping (Bool) -> Void) -> (any InputTap)?
    private let subscribe: Subscribe
    private let makeTap: MakeTap
    private var unsubscribe: (() -> Void)?
    private var subscription: UUID?
    private var tap: (any InputTap)?
    private var tapID: UUID?
    private var probe: Task<Void, Never>?
    private var health = BoundaryHealth()

    init(subscribe: @escaping Subscribe = { receive in
        guard let monitor = WordBoundaryMonitor(onBoundary: receive) else { return nil }
        return { monitor.stop() }
    }, makeTap: @escaping MakeTap = {
        FirstLetterTap(witnessOnly: $0, initial: $1, spaceWitness: $2, onRecovery: $3)
    }) {
        self.subscribe = subscribe
        self.makeTap = makeTap
    }

    var connected: Bool { unsubscribe != nil }
    var readyForInitial: Bool { tap?.witnessOnly == false && tap?.active == true }

    func connect(_ receive: @escaping Receive) -> Bool {
        let id = UUID()
        guard let next = subscribe({ [weak self] event in
            guard self?.subscription == id else { return }
            receive(event)
        }) else { return false }
        observed()
        subscription = id
        unsubscribe?()
        unsubscribe = next
        return true
    }

    func configureTap(capitalize: Bool, passiveAllowed: Bool, initial: @escaping (pid_t, String, UInt16) -> UInt16?,
                      witness: @escaping () -> Void, recovery: @escaping (Bool) -> Void) {
        guard capitalize || passiveAllowed else { stopTap(); return }
        if tap?.active == true, tap?.witnessOnly == !capitalize { return }
        stopTap()
        let id = UUID()
        tapID = id
        tap = makeTap(!capitalize, initial, { [weak self] in
            if self?.tapID == id { witness() }
        }, { [weak self] active in
            if capitalize, self?.tapID == id { recovery(active) }
        })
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
        tapID = nil
        tap?.stop()
        tap = nil
    }

    func stop() {
        stopTap()
        subscription = nil
        unsubscribe?()
        unsubscribe = nil
    }

    isolated deinit { stop() }
}
