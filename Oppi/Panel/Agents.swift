import SwiftUI

/// Every agent the operator added, and what they chose in Settings.
@MainActor
@Observable
final class Agents {
    private(set) var configuration: Configuration
    private(set) var pages: [AgentPage] = []
    /// Every agent's inbox in one page, with two agents or more.
    private(set) var desk: AgentPage?
    var selected: AgentHome.ID? {
        didSet { if selected != oldValue { resting?.cancel() } }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var bun: String?
    /// The wait between two looks. Only this is ever cut short, never a page on its way.
    @ObservationIgnored private var resting: Task<Void, any Error>?
    /// Whether any of the panel can be seen.
    @ObservationIgnored var isShown = false {
        didSet { if isShown != oldValue { resting?.cancel() } }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        configuration = .load(from: defaults)
        pages = configuration.homes.map { AgentPage(home: $0) }
        desk = AgentPage(deskFor: configuration.homes)
        selected = pages.first?.id
    }

    /// The tabs, in the order the panel shows them.
    var tabs: [AgentPage] { [desk].compactMap(\.self).filter(\.isSupported) + pages }
    var current: AgentPage? { tabs.first { $0.id == selected } ?? pages.first }
    var waiting: Int { pages.map(\.waiting).reduce(0, +) }

    /// Keeps every page current for as long as the app runs, since the icon counts them all: closely while the panel is
    /// open, and seldom while it isn't, which is nearly always.
    func start() {
        Task {
            while true {
                let found = await refresh()
                let wait: Duration = !found ? .seconds(30) : isShown ? .seconds(2) : .seconds(15)
                let rest = Task { try await Task.sleep(for: wait, tolerance: wait / 2) }
                resting = rest
                _ = await rest.result
            }
        }
    }

    /// Whether the plugin could be reached. Finding it starts a shell, so a miss waits longer before the next look. Each
    /// page then goes at its own pace, so a slow home holds up no other.
    private func refresh() async -> Bool {
        guard !pages.isEmpty else { return true }
        do {
            let plugin = try await plugin()
            let redrawAfter: Duration = isShown ? .seconds(60) : .seconds(300)
            // The pages count for the icon, seen or not. The one of every agent repeats them, so it loads once the panel is
            // open, ready for its tab, and then waits until it is chosen. While the plugin is too old for it there is no
            // tab to choose, so it is asked again whenever the panel is open.
            for page in pages + [desk].compactMap(\.self).filter({ isShown && ($0 === current || !$0.isSupported || !$0.isLoaded(from: plugin)) }) {
                Task { await page.refresh(from: plugin, redrawAfter: redrawAfter) }
            }
            return true
        } catch {
            pages.forEach { $0.problem = error.localizedDescription }
            return false
        }
    }

    /// Adds the agent in `folder` once the plugin says it is one. The first also brings the plugin's folder.
    func add(_ folder: URL, plugin pluginFolder: URL? = nil) async throws {
        guard configuration.home(at: folder.path) == nil else { throw Refusal("That agent is already here.") }
        guard let pluginFolder = pluginFolder ?? configuration.pluginFolder else { throw Refusal("Choose the plugin's folder in Settings.") }
        let home = AgentHome(id: UUID(), folder: folder)
        try await plugin(in: pluginFolder).check(home)
        change {
            $0.pluginFolder = pluginFolder
            $0.homes.append(home)
        }
        pages.append(AgentPage(home: home))
        gather()
        selected = home.id
        resting?.cancel()
    }

    func remove(_ id: AgentHome.ID) {
        change { $0.homes.removeAll { $0.id == id } }
        if let page = pages.first(where: { $0.id == id }) {
            page.close()
        }
        pages.removeAll { $0.id == id }
        gather()
    }

    private func gather() {
        desk?.close()
        desk = AgentPage(deskFor: configuration.homes)
    }

    func move(from source: IndexSet, to destination: Int) {
        change { $0.homes.move(fromOffsets: source, toOffset: destination) }
        pages.move(fromOffsets: source, toOffset: destination)
        gather()
    }

    func changeHeartbeat(of id: AgentHome.ID, _ edit: (inout HeartbeatSettings) -> Void) {
        change {
            guard let index = $0.homes.firstIndex(where: { $0.id == id }) else { return }
            var settings = $0.homes[index].heartbeat ?? HeartbeatSettings()
            edit(&settings)
            $0.homes[index].heartbeat = settings
        }
    }

    func show(_ calendar: CalendarChoice, _ isOn: Bool, to id: AgentHome.ID) {
        change {
            guard let index = $0.homes.firstIndex(where: { $0.id == id }) else { return }
            let others = ($0.homes[index].calendars ?? []).filter { $0.id != calendar.id }
            $0.homes[index].calendars = isOn ? others + [calendar] : others
        }
    }

    func choose(_ workstation: WorkstationName) {
        change { $0.workstation = workstation }
    }

    func showNotifications(_ isOn: Bool) {
        change { $0.isQuiet = !isOn }
    }

    func choosePlugin(_ folder: URL) throws {
        try Plugin.validate(folder)
        change { $0.pluginFolder = folder }
        pages.forEach { $0.reload() }
        desk?.reload()
        resting?.cancel()
    }

    private func change(_ edit: (inout Configuration) -> Void) {
        edit(&configuration)
        configuration.save(to: defaults)
    }

    /// The plugin the first agent runs, when it isn't the one in use: a marketplace update puts each version in a new folder.
    var firstAgentsPlugin: URL? {
        guard let used = configuration.homes.first.flatMap({ Plugin.used(by: $0.folder) }), used.path != configuration.pluginFolder?.path,
              (try? Plugin.validate(used)) != nil
        else { return nil }
        return used
    }

    func plugin() async throws -> Plugin {
        guard let folder = configuration.pluginFolder else { throw Refusal("Choose the plugin's folder in Settings.") }
        return try await plugin(in: folder)
    }

    private func plugin(in folder: URL) async throws -> Plugin {
        try Plugin.validate(folder)
        if let bun, FileManager.default.isExecutableFile(atPath: bun) {
            return Plugin(folder: folder, bun: bun)
        }
        let found = try await Plugin.findBun()
        bun = found
        return Plugin(folder: folder, bun: found)
    }
}
