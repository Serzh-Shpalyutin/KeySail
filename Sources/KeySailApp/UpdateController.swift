import AppKit
import Combine
import Sparkle

/// Sparkle owns transport, signature checks, installation and relaunch.
/// Source/developer builds have no configured feed and never contact it.
@MainActor
final class UpdateController: NSObject, ObservableObject, @preconcurrency SPUStandardUserDriverDelegate {
    @Published private(set) var availableVersion: String?
    @Published private(set) var automaticChecks = false
    @Published private(set) var configured = false
    @Published private(set) var canCheck = false
    private var controller: SPUStandardUpdaterController?
    private var observations: [AnyCancellable] = []

    func start() {
        guard controller == nil,
              let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
              !feed.isEmpty,
              let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
              Data(base64Encoded: key)?.count == 32 else { return }
        let updater = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: self)
        controller = updater
        configured = true
        observations = [
            updater.updater.publisher(for: \.canCheckForUpdates).sink { [weak self] in self?.canCheck = $0 },
            updater.updater.publisher(for: \.automaticallyChecksForUpdates).sink { [weak self] in self?.automaticChecks = $0 }
        ]
        updater.startUpdater()
        // Explicit startup check is supported by Sparkle before the first run-loop cycle.
        if updater.updater.automaticallyChecksForUpdates {
            updater.updater.checkForUpdatesInBackground()
        }
    }

    func check() {
        guard let controller, controller.updater.canCheckForUpdates else { return }
        controller.checkForUpdates(nil)
    }

    func setAutomaticChecks(_ enabled: Bool) {
        guard let controller else { return }
        controller.updater.automaticallyChecksForUpdates = enabled
    }

    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        // A background keyboard utility must not interrupt typing. The status menu
        // brings Sparkle's existing update window forward on the user's click.
        return immediateFocus
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        availableVersion = update.displayVersionString
    }

    func standardUserDriverWillFinishUpdateSession() { availableVersion = nil }
}
