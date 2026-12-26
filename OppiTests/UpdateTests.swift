@testable import Oppi
import Sparkle
import Testing

@MainActor
struct UpdateTests {
    @Test func aNewVersionDownloadsOnItsOwnAndInstallsOnlyWhenAsked() {
        let updates = Updates()
        var answers: [SPUUserUpdateChoice] = []

        updates.found("1.1", isWaiting: false) { answers.append($0) }
        #expect(answers == [.install])
        #expect(updates.state == .downloading(version: "1.1", done: nil))

        updates.showDownloadDidReceiveExpectedContentLength(200)
        updates.showDownloadDidReceiveData(ofLength: 50)
        #expect(updates.state == .downloading(version: "1.1", done: 0.25))

        updates.showReady { answers.append($0) }
        #expect(updates.state == .ready(version: "1.1"))
        #expect(answers.count == 1)

        updates.install()
        updates.install()
        #expect(updates.state == .installing)
        #expect(answers == [.install, .install])
    }

    @Test func oneLeftWaitingAsksInsteadOfQuittingAtOnce() {
        let updates = Updates()
        var answers: [SPUUserUpdateChoice] = []
        updates.found("1.1", isWaiting: true) { answers.append($0) }
        #expect(answers.isEmpty)
        #expect(updates.state == .ready(version: "1.1"))
    }

    @Test func whatACheckFoundStaysOnShowAndAnAbandonedOneDoesNot() {
        let updates = Updates()
        updates.showUserInitiatedUpdateCheck {}
        updates.showUpdateNotFoundWithError(Refusal("none")) {}
        updates.dismissUpdateInstallation()
        #expect(updates.state == .current)

        updates.found("1.1", isWaiting: false) { _ in }
        updates.dismissUpdateInstallation()
        #expect(updates.state == .idle)
    }
}
