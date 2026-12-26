import AppKit
import SwiftUI

struct CalendarSettingsView: View {
    let agents: Agents
    let calendars: Calendars
    @State private var chosen: AgentHome.ID?

    private var page: AgentPage? { agents.pages.first { $0.id == chosen } ?? agents.pages.first }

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
                if calendars.access == .allowed, let page {
                    Picker("Agent", selection: Binding { page.id } set: { chosen = $0 }) {
                        ForEach(agents.pages) { Text($0.label.title).tag($0.id) }
                    }
                }
            } footer: {
                Text(note)
            }
            if calendars.access == .allowed, let page { choices(for: page) }
        }
        .formStyle(.grouped)
        .task { await calendars.list() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await calendars.list() }
        }
    }

    @ViewBuilder
    private func choices(for page: AgentPage) -> some View {
        let ticked = agents.configuration.homes.first { $0.id == page.id }?.calendars ?? []
        let missing = calendars.all.isEmpty ? [] : ticked.filter { choice in !calendars.all.contains { $0.id == choice.id } }
        let accounts = Dictionary(grouping: calendars.all, by: \.account).sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }

        ForEach(missing) { choice in
            LabeledContent("\(choice.title) (\(choice.account)) can't be found. Choose it again, or remove it. Until then nothing is shared.") {
                Button("Remove") { agents.show(choice, false, to: page.id) }
            }
        }
        ForEach(accounts, id: \.key) { account, found in
            Section(account) {
                ForEach(found.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) { choice in
                    Toggle(choice.title, isOn: Binding { ticked.contains { $0.id == choice.id } } set: { agents.show(choice, $0, to: page.id) })
                        .toggleStyle(.checkbox)
                }
            }
        }
    }

    private var note: String {
        if let problem = calendars.problem { return problem }
        guard calendars.access == .allowed else { return "Oppi only reads your calendar. It never adds, changes or removes anything." }
        guard let page else { return "Add an agent first." }
        let name = page.label.name
        let seen = """
        \(name) sees titles, times and calendar names for the next 30 days, never places, notes or guests. \
        These go to its AI provider, and may be kept in its reports and session notes. \
        Invitations you haven't answered are only counted.
        """
        guard let count = calendars.unclear[page.id], count > 0 else { return seen }
        return "\(seen) \(count) with guests \(count == 1 ? "doesn't" : "don't") say whether you're one of them, so \(name) isn't told."
    }

    private func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") { NSWorkspace.shared.open(url) }
    }
}
