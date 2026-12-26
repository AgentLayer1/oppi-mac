import AppKit
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var agents: Agents?
    private var panel: PanelController?
    private var settings: SettingsWindow?
    private var heartbeats: Heartbeats?
    private var calendars: Calendars?
    private let updates = Updates()
    /// Set once quitting needs no question: agreed to, a newer copy taking over, or the Mac shutting down.
    private var mayQuit = false

    func applicationDidFinishLaunching(_: Notification) {
        // Xcode runs the tests inside the app, which then has nothing of its own to show.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        // One octopus in the menu bar: started again by any route, the newest takes over.
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").filter { $0 != .current }
        others.forEach { $0.terminate() }
        NSApp.mainMenu = mainMenu()
        let agents = Agents()
        self.agents = agents
        UNUserNotificationCenter.current().delegate = self
        let heartbeats = Heartbeats(agents: agents)
        self.heartbeats = heartbeats
        let calendars = Calendars(agents: agents)
        self.calendars = calendars
        let settings = SettingsWindow(agents: agents, heartbeats: heartbeats, calendars: calendars, updates: updates)
        self.settings = settings
        panel = PanelController(agents: agents, heartbeats: heartbeats, updates: updates, openSettings: settings.show) { [updates] in
            settings.showUpdates()
            updates.check()
        }
        agents.start()
        calendars.start()
        Task {
            // The one it replaces turns its heartbeats off as it goes, which must not land on ones started here. It takes
            // under 20 seconds.
            for _ in 0 ..< 150 where others.contains(where: { !$0.isTerminated }) {
                try? await Task.sleep(for: .milliseconds(200))
            }
            heartbeats.start()
        }
        updates.start()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(powerOff), name: NSWorkspace.willPowerOffNotification, object: nil)
        panel?.restore()
        if agents.configuration.homes.isEmpty {
            settings.show()
        }
    }

    /// Quitting stops the heartbeats, so it asks first, then gives them time to finish properly.
    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        guard let heartbeats, !heartbeats.running.isEmpty else { return .terminateNow }
        let isReplaced = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").count > 1
        guard mayQuit || isReplaced || updates.state == .installing || agreesToStop(heartbeats.running) else { return .terminateCancel }
        Task {
            await heartbeats.endAll()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private func agreesToStop(_ homes: [AgentHome]) -> Bool {
        let names = homes.map { AgentLabel.read(for: $0).name }.sorted().formatted(.list(type: .and))
        let alert = NSAlert()
        alert.messageText = "Quit and stop \(names)'s heartbeat?"
        alert.informativeText = "Scheduled jobs won't run until Oppi is open again."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }

    @objc private func powerOff() {
        mayQuit = true
    }

    // A second launch from Finder is how someone looks for an app with no Dock icon.
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        panel?.show()
        return false
    }

    @objc private func showSettings() {
        settings?.show()
    }

    /// Never seen, since the app has no menu bar of its own, but ⌘C, ⌘V, ⌘W and ⌘, only work through one.
    private func mainMenu() -> NSMenu {
        let app = NSMenu()
        app.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        app.addItem(withTitle: "Close", action: #selector(NSWindow.performClose), keyEquivalent: "w")
        app.addItem(withTitle: "Quit Oppi", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")

        let main = NSMenu()
        for menu in [app, edit] {
            let item = NSMenuItem()
            item.submenu = menu
            main.addItem(item)
        }
        return main
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    /// Shown even while the panel is open: it may be on another agent.
    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, willPresent _: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    /// A click opens the panel on the agent it came from.
    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let home = Notice.home(of: response)
        await MainActor.run {
            if let home { agents?.selected = home }
            panel?.show()
        }
    }
}
