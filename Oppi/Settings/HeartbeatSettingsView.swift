import SwiftUI

struct HeartbeatSettingsView: View {
    let agents: Agents
    let heartbeats: Heartbeats

    var body: some View {
        Form {
            ForEach(agents.pages) { page in
                Section {
                    row(page)
                }
            }
            Section {} footer: {
                Text("A heartbeat runs an agent's jobs as they come due. It stops when Oppi quits.")
            }
        }
        .formStyle(.grouped)
        .overlay {
            if agents.pages.isEmpty { ContentUnavailableView("Add an agent first", systemImage: "waveform.path.ecg") }
        }
    }

    @ViewBuilder
    private func row(_ page: AgentPage) -> some View {
        let settings = agents.configuration.homes.first { $0.id == page.id }?.heartbeat ?? HeartbeatSettings()
        let state = heartbeats.states[page.id] ?? .off
        Toggle(isOn: change(page.id, settings.isOn, \.isOn)) {
            Text(page.label.title)
            Text(state.line)
        }
        // There before the switch is on: turning it on starts whichever is chosen.
        Picker(selection: change(page.id, settings.engine, \.engine)) {
            ForEach(HeartbeatSettings.Engine.allCases, id: \.self) { Text($0.title).tag($0) }
        } label: {
            Text("Run with")
            Text(settings.engine.summary)
        }
        if settings.isOn, settings.engine == .claude {
            Picker("Check for work every", selection: change(page.id, settings.everyMinutes, \.everyMinutes)) {
                ForEach(HeartbeatSettings.intervals, id: \.self) { Text($0 < 60 ? "\($0) minutes" : "\($0 / 60) hours").tag($0) }
            }
            if state.hasSession || state == .restarting {
                HStack {
                    Group {
                        Button("Show Session") { heartbeats.show(page) }
                        Button("Restart") { heartbeats.restart(page.id) }
                    }
                    .disabled(!state.hasSession)
                    if state.isChanging { ProgressView().controlSize(.small) }
                }
            }
        }
    }

    private func change<Value>(_ id: AgentHome.ID, _ now: Value, _ path: WritableKeyPath<HeartbeatSettings, Value>) -> Binding<Value> {
        Binding { now } set: { value in agents.changeHeartbeat(of: id) { $0[keyPath: path] = value } }
    }
}

private extension HeartbeatState {
    var hasSession: Bool {
        if case .working = self { true } else { [.starting, .stuck].contains(self) }
    }

    var line: String {
        switch self {
        case .off: "Off"
        case .starting: "Starting…"
        case let .working(since):
            since.map { "Running since \($0.formatted(.dateTime.weekday().day().month().hour().minute()))" } ?? "Running"
        case .checking: "Running, checks only"
        case let .elsewhere(title): "Running in another session, \(title). Type /heartbeat off there and Oppi takes over."
        case .restarting: "Restarting…"
        case let .failing(why): "Can't start, and still trying. \(why)"
        case .stuck: "Not beating. Show the session to see why."
        }
    }
}
