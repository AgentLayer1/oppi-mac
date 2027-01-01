import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct AgentSettings: View {
    let agents: Agents
    @State private var choosing: Choice?
    @State private var isChoosing = false
    @State private var isAdding = false
    @State private var problem: String?
    @State private var notice: String?
    /// The first agent, and the plugin its settings name, while the operator decides whether Oppi may run it.
    @State private var found: (home: URL, plugin: URL)?

    /// The first agent also brings the plugin's folder. It is asked for only when the agent's settings don't name one.
    private enum Choice {
        case home
        case plugin(for: URL)
    }

    var body: some View {
        VStack(spacing: 0) {
            List {
                ForEach(agents.pages) { page in
                    AgentRow(page: page) { agents.remove(page.id) }
                }
                .onMove(perform: agents.move)
            }
            .listStyle(.inset)
            .overlay {
                if agents.pages.isEmpty { ContentUnavailableView("No agents yet", systemImage: "person.2") }
            }
            Divider()
            HStack {
                Text(problem ?? notice ?? "Drag to change the order of the tabs.")
                    .font(.callout)
                    .foregroundStyle(problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                Spacer()
                if isAdding { ProgressView().controlSize(.small) }
                Button("Add an Agent…") { choose(.home) }.disabled(isAdding)
            }
            .padding(12)
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.folder]) { result in
            guard case let .success(folder) = result else { return }
            switch choosing {
            case .home:
                // The picker can't make way for another, or for a question, while it is still closing.
                if let plugin = agents.configuration.pluginFolder {
                    add(folder, plugin: plugin)
                } else if let plugin = Plugin.used(by: folder) {
                    Task { found = (folder, plugin) }
                } else {
                    Task { choose(.plugin(for: folder)) }
                }
            case let .plugin(home):
                add(home, plugin: folder)
            case nil:
                break
            }
        }
        .fileDialogMessage(message)
        .confirmationDialog(
            "Run the plugin in \(found?.plugin.tilde ?? "this folder")?",
            isPresented: Binding { found != nil } set: { if !$0 { found = nil } },
            presenting: found
        ) { found in
            Button("Use It") { add(found.home, plugin: found.plugin) }
            Button("Choose Another…") { Task { choose(.plugin(for: found.home)) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This agent's settings name it. Oppi runs the code in this folder for every agent you add.")
        }
    }

    private var message: LocalizedStringKey {
        if case .plugin = choosing { "Choose the agentlayer plugin's folder. Oppi runs the code in it." } else { "Choose the agent's folder." }
    }

    private func choose(_ choice: Choice) {
        problem = nil
        notice = nil
        choosing = choice
        isChoosing = true
    }

    private func add(_ folder: URL, plugin: URL?) {
        let isFirst = agents.configuration.pluginFolder == nil
        isAdding = true
        Task {
            defer { isAdding = false }
            do {
                try await agents.add(folder, plugin: plugin)
                if isFirst, let plugin { notice = "Using the plugin in \(plugin.tilde). Change it in General." }
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

private struct AgentRow: View {
    let page: AgentPage
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
            Text(page.label.emoji ?? "").font(.title2)
            VStack(alignment: .leading) {
                Text(page.label.name)
                Text(page.home?.folder.tilde ?? "")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Remove", systemImage: "minus.circle", action: remove)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Remove from Oppi. The agent's folder stays as it is.")
        }
        .padding(.vertical, 4)
    }
}

struct WorkstationSettings: View {
    let agents: Agents
    @State private var access: Access?
    @State private var checksAgain = 0

    var body: some View {
        Form {
            Section {
                Picker("Open sessions in", selection: Binding { agents.configuration.workstation } set: { agents.choose($0) }) {
                    ForEach(WorkstationName.allCases, id: \.self) { Text($0 == .rex ? "Rex (recommended)" : $0.title).tag($0) }
                }
            } footer: {
                Text(note)
            }
            if agents.configuration.workstation != .clipboard { connection }
        }
        .formStyle(.grouped)
        // One task for both, so a new choice or another press always stops the check before it.
        .task(id: Check(workstation: agents.configuration.workstation, again: checksAgain)) { await check() }
    }

    private var note: String {
        let sessions = agents.configuration.workstation == .clipboard
            ? "Start and Discuss copy a command to paste in any terminal. "
            : ""
        return sessions + "Folders, pages and documents open in Finder and your default apps."
    }

    private var connection: some View {
        Section {
            LabeledContent("Connection") {
                if let access { AccessLabel(access: access, name: agents.configuration.workstation.title) } else { ProgressView().controlSize(.small) }
            }
            if case .notInstalled = access, let download = agents.configuration.workstation.download {
                Link("Download \(agents.configuration.workstation.title)", destination: download)
            }
            Button("Check Again") { checksAgain += 1 }
        }
    }

    private func check() async {
        access = nil
        let found = await agents.configuration.workstation.workstation.check()
        if !Task.isCancelled { access = found }
    }

    private struct Check: Equatable {
        let workstation: WorkstationName
        let again: Int
    }
}

private struct AccessLabel: View {
    let access: Access
    let name: String

    var body: some View {
        switch access {
        case .ready: Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .notInstalled: Label("\(name) isn't in Applications", systemImage: "xmark.circle")
        case let .denied(howToFix): Label(howToFix, systemImage: "lock")
        case let .failed(why): Label(why, systemImage: "exclamationmark.triangle")
        }
    }
}

struct GeneralSettings: View {
    let agents: Agents
    let updates: Updates
    @State private var login = SMAppService.mainApp.status
    @State private var isChoosing = false
    @State private var problem: String?
    @State private var other: URL?

    var body: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: Binding { login == .enabled } set: { isOn in
                    attempt { isOn ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
                    login = SMAppService.mainApp.status
                })
            } footer: {
                if login == .requiresApproval { Text("Allow Oppi in System Settings, under Login Items.") }
            }
            UpdateSettings(updates: updates)
            Section {
                LabeledContent("Plugin") {
                    Text(agents.configuration.pluginFolder?.tilde ?? "Not chosen yet")
                    Button("Choose…") { isChoosing = true }
                }
                if let other, let first = agents.pages.first {
                    LabeledContent("\(first.label.name) runs \(other.tilde)") {
                        Button("Use It") { attempt { try agents.choosePlugin(other) } }
                    }
                }
            } footer: {
                Text(problem ?? "Oppi runs the code in this folder.")
            }
        }
        .formStyle(.grouped)
        .onAppear {
            login = SMAppService.mainApp.status
            other = agents.firstAgentsPlugin
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.folder]) { result in
            attempt { try agents.choosePlugin(result.get()) }
        }
    }

    private func attempt(_ work: () throws -> Void) {
        do {
            try work()
            problem = nil
            other = agents.firstAgentsPlugin
        } catch {
            problem = error.localizedDescription
        }
    }
}
