import AppKit
import SwiftUI

struct CalendarSettingsView: View {
    let reader: CalendarReader
    @State private var access = CalendarReader.access
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("Calendar access") {
                    switch access {
                    case .allowed: Label("Allowed", systemImage: "checkmark")
                    case .notAsked: Button("Allow") { ask() }
                    case .refused: Button("Open System Settings") { openSystemSettings() }
                    }
                }
            } footer: {
                Text(problem ?? "Oppi only reads your calendar. It never adds, changes or removes anything.")
            }
        }
        .formStyle(.grouped)
        .onAppear { access = CalendarReader.access }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            access = CalendarReader.access
        }
    }

    private func ask() {
        Task {
            do {
                try await reader.askPermission()
                problem = nil
            } catch {
                problem = "macOS couldn't ask: \(error.localizedDescription)"
            }
            access = CalendarReader.access
        }
    }

    private func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") { NSWorkspace.shared.open(url) }
    }
}
