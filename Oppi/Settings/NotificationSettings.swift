import AppKit
import SwiftUI
import UserNotifications

struct NotificationSettings: View {
    let agents: Agents
    @State private var isBlocked = false

    private var isOn: Bool { agents.configuration.isQuiet != true }

    var body: some View {
        Form {
            Section {
                Toggle("Show notifications", isOn: Binding { isOn } set: { isOn in
                    agents.showNotifications(isOn)
                    Task {
                        if isOn { await Notice.askPermission() }
                        await check()
                    }
                })
            } footer: {
                Text("When a job has something for you, or an agent leaves a proposal or a note. Click one to open that agent. Everything waits in the inbox either way.")
            }
            if isOn, isBlocked {
                LabeledContent("macOS is blocking them") {
                    Button("Open System Settings") { openSystemSettings() }
                }
            }
        }
        .formStyle(.grouped)
        .task { await check() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await check() }
        }
    }

    private func openSystemSettings() {
        let pane = "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
        if let url = URL(string: "\(pane)?id=\(Bundle.main.bundleIdentifier ?? "")") { NSWorkspace.shared.open(url) }
    }

    private func check() async {
        isBlocked = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }
}
