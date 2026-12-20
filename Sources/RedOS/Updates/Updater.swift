import Foundation
import Observation
import RedOSCore
import Sparkle

/// Sparkle updates from the appcast in the GitHub repo; the beta channel is opt-in.
@MainActor
@Observable
final class Updater {
    nonisolated static let betaKey = "updates.beta"

    private(set) var canCheckForUpdates = false
    @ObservationIgnored private let delegate = ChannelDelegate()
    @ObservationIgnored private let controller: SPUStandardUpdaterController
    @ObservationIgnored private var observation: NSKeyValueObservation?

    init() {
        controller = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: delegate, userDriverDelegate: nil
        )
        observation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] in
            let updater = $0
            _ = $1
            Task { @MainActor in self?.canCheckForUpdates = updater.canCheckForUpdates }
        }
    }

    var automaticallyChecks: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    var receivesBetas: Bool {
        get { UserDefaults.standard.bool(forKey: Self.betaKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.betaKey)
            // A cached appcast would hide the other channel until the next scheduled check.
            controller.updater.resetUpdateCycleAfterShortDelay()
        }
    }

    func checkForUpdates() {
        Timing.note("updates: check from \(controller.updater.feedURL?.absoluteString ?? "no feed URL")")
        controller.checkForUpdates(nil)
    }
}

/// Also writes how each check ended in `timing.log`: Sparkle's own messages are only in the system log, which
/// needs admin rights to read.
private final class ChannelDelegate: NSObject, SPUUpdaterDelegate {
    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        UserDefaults.standard.bool(forKey: Updater.betaKey) ? ["beta"] : []
    }

    func updater(_ updater: SPUUpdater, didFinishLoading appcast: SUAppcast) {
        Timing.note("updates: feed loaded, \(appcast.items.count) items")
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        Timing.note("updates: no update · " + ErrorReport.describe(error))
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
        Timing.note("updates: failed · " + ErrorReport.describe(error))
    }
}
