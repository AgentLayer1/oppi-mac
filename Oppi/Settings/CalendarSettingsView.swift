import AppKit
import SwiftUI

struct CalendarSettingsView: View {
    let calendars: Calendars

    var body: some View {
        Form {
            Section {
                LabeledContent("Calendar access") {
                    switch calendars.access {
                    case .allowed: Label("Allowed", systemImage: "checkmark")
                    case .notAsked: Button("Allow") { Task { await calendars.ask() } }
                    case .refused: Button("Open System Settings") { openSystemSettings() }
                    }
                }
            } footer: {
                Text(calendars.problem ?? "Oppi only reads your calendar. It never adds, changes or removes anything.")
            }
        }
        .formStyle(.grouped)
        .task { await calendars.list() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await calendars.list() }
        }
    }

    private func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") { NSWorkspace.shared.open(url) }
    }
}
