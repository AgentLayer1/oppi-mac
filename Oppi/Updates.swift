import Foundation
import Observation
import Sparkle

/// New versions of Oppi: found and downloaded on their own, installed when the operator says so. Sparkle does the work,
/// and this is the face it shows.
@MainActor
@Observable
final class Updates: NSObject, SPUUserDriver {
    enum State: Equatable {
        case idle
        case checking
        case current
        /// How far along it is, once the size is known.
        case downloading(version: String, done: Double?)
        case ready(version: String)
        case installing
        case failed(String)
    }

    private(set) var state = State.idle
    /// Whether Oppi looks on its own, once a day.
    var isAutomatic = false {
        didSet { if isAutomatic != oldValue { updater?.automaticallyChecksForUpdates = isAutomatic } }
    }
    var lastCheck: Date? { updater?.lastUpdateCheckDate }

    @ObservationIgnored private var updater: SPUUpdater?
    @ObservationIgnored private var expected: UInt64 = 0
    @ObservationIgnored private var received: UInt64 = 0
    /// Sparkle's question, whether to install, kept until the operator clicks.
    @ObservationIgnored private var answer: ((SPUUserUpdateChoice) -> Void)?

    /// A debug build is never replaced by a release.
    func start() {
        #if !DEBUG
            let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: nil)
            do {
                try updater.start()
                self.updater = updater
                isAutomatic = updater.automaticallyChecksForUpdates
            } catch {
                state = .failed(error.localizedDescription)
            }
        #endif
    }

    func check() {
        guard let updater else { return state = .failed("This copy of Oppi doesn't update itself.") }
        updater.checkForUpdates()
    }

    func install() {
        guard case .ready = state, let answer else { return }
        self.answer = nil
        state = .installing
        answer(.install)
    }

    func found(_ version: String, isWaiting: Bool, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        if isWaiting {
            // Downloaded before a restart: this answer would quit Oppi at once.
            hold(version, reply)
        } else {
            (expected, received) = (0, 0)
            state = .downloading(version: version, done: nil)
            reply(.install)
        }
    }

    private func hold(_ version: String, _ reply: @escaping (SPUUserUpdateChoice) -> Void) {
        answer = reply
        state = .ready(version: version)
    }

    private func progress(_ done: Double?) {
        guard case let .downloading(version, _) = state else { return }
        state = .downloading(version: version, done: done)
    }

    // MARK: SPUUserDriver

    func show(_: SPUUpdatePermissionRequest) async -> SUUpdatePermissionResponse {
        SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false)
    }

    func showUserInitiatedUpdateCheck(cancellation _: @escaping () -> Void) {
        state = .checking
    }

    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        found(item.displayVersionString, isWaiting: state.stage == .installing, reply: reply)
    }

    func showDownloadInitiated(cancellation _: @escaping () -> Void) {}

    func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) {
        expected = length
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        received += length
        progress(expected > 0 ? min(Double(received) / Double(expected), 1) : nil)
    }

    func showDownloadDidStartExtractingUpdate() {
        progress(1)
    }

    func showExtractionReceivedProgress(_: Double) {}

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard case let .downloading(version, _) = state else { return reply(.dismiss) }
        hold(version, reply)
    }

    func showInstallingUpdate(withApplicationTerminated _: Bool, retryTerminatingApplication _: @escaping () -> Void) {
        state = .installing
    }

    func showUpdateInstalledAndRelaunched(_: Bool, acknowledgement: @escaping () -> Void) {
        acknowledgement()
    }

    func showUpdateNotFoundWithError(_: any Error, acknowledgement: @escaping () -> Void) {
        state = .current
        acknowledgement()
    }

    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        state = .failed(error.localizedDescription)
        acknowledgement()
    }

    /// Sparkle's last word after every check. What it found out stays on show.
    func dismissUpdateInstallation() {
        answer = nil
        switch state {
        case .current, .failed: break
        default: state = .idle
        }
    }

    func showUpdateReleaseNotes(with _: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_: any Error) {}
    func showUpdateInFocus() {}
}
