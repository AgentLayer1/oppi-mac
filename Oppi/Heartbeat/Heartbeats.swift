import Foundation
import Observation

/// Every agent's heartbeat this app keeps up.
@MainActor
@Observable
final class Heartbeats {
    private(set) var states: [AgentHome.ID: HeartbeatState]

    @ObservationIgnored private let agents: Agents
    @ObservationIgnored private var kept: [AgentHome.ID: Kept] = [:]
    @ObservationIgnored private var resting: Task<Void, any Error>?
    @ObservationIgnored private var isEnding = false
    /// Keeps macOS from slowing the app, and the sessions it holds, while any heartbeat is on.
    @ObservationIgnored private var activity: (any NSObjectProtocol)?

    private struct Kept {
        var session: HeartbeatSession?
        var lastSession: String?
        var failures = 0
        /// Awake time, which stands still while the Mac sleeps.
        var quietSince = ProcessInfo.processInfo.systemUptime
        var endedAt = -TimeInterval.infinity
    }

    init(agents: Agents, states: [AgentHome.ID: HeartbeatState] = [:]) {
        self.agents = agents
        self.states = states
    }

    /// The agents whose heartbeat needs the operator to look.
    var needsLook: Bool { states.values.contains(.stuck) }
    var running: [AgentHome] { agents.configuration.homes.filter { kept[$0.id]?.session != nil } }

    func start() {
        Task {
            while !isEnding {
                await look()
                let rest = Task { try await Task.sleep(for: .seconds(30), tolerance: .seconds(10)) }
                resting = rest
                _ = await rest.result
            }
        }
    }

    func change(_ id: AgentHome.ID, _ edit: (inout HeartbeatSettings) -> Void) throws {
        try agents.changeHeartbeat(of: id, edit)
        resting?.cancel()
    }

    /// Ends the session, and lets the rule open a fresh one.
    func restart(_ id: AgentHome.ID) {
        Task {
            await kept[id]?.session?.end()
            kept[id]?.failures = 0
            resting?.cancel()
        }
    }

    func show(_ page: AgentPage) {
        kept[page.id]?.session?.show(title: page.label.name)
    }

    /// Turns every heartbeat this app runs off, all at once.
    func endAll() async {
        isEnding = true
        resting?.cancel()
        await withTaskGroup { group in
            for session in kept.values.compactMap(\.session) {
                group.addTask { await session.end() }
            }
        }
    }

    private func look() async {
        let homes = agents.configuration.homes
        for id in kept.keys where !homes.contains(where: { $0.id == id }) {
            await kept[id]?.session?.end()
            kept[id] = nil
            states[id] = nil
        }
        for home in homes where !isEnding {
            await look(at: home)
        }
        keepAwake(homes.contains { $0.heartbeat?.isOn == true })
    }

    private func look(at home: AgentHome) async {
        let settings = home.heartbeat ?? HeartbeatSettings()
        let mine = kept[home.id] ?? Kept()
        let uptime = ProcessInfo.processInfo.systemUptime
        let rule = HeartbeatRule(
            isOn: settings.isOn,
            session: mine.session?.id,
            lastSession: mine.lastSession,
            record: .read(home),
            quietFor: uptime - mine.quietSince,
            failures: mine.failures,
            endedAgo: uptime - mine.endedAt
        )
        let (step, state) = rule.step(at: .now)
        if states[home.id] != state { states[home.id] = state }
        if state == .working {
            kept[home.id]?.quietSince = uptime
            kept[home.id]?.failures = 0
        }
        switch step {
        case .none: break
        case .start: await open(home, settings)
        case .stop: await mine.session?.end()
        }
    }

    private func open(_ home: AgentHome, _ settings: HeartbeatSettings) async {
        guard let plugin = try? await agents.plugin(), let launcher = try? await plugin.check(home) else {
            states[home.id] = .restarting
            return
        }
        guard !isEnding, kept[home.id]?.session == nil else { return }
        let id = UUID().uuidString.lowercased()
        let command = HeartbeatSession.command(settings, launcher: launcher, id: id)
        let session = HeartbeatSession(home: home, id: id, command: command, environment: plugin.environment(for: home)) { [weak self] in
            self?.ended(home.id)
        }
        var mine = kept[home.id] ?? Kept()
        mine.session = session.isRunning ? session : nil
        mine.lastSession = id
        if !session.isRunning {
            mine.failures += 1
            mine.endedAt = ProcessInfo.processInfo.systemUptime
        }
        mine.quietSince = ProcessInfo.processInfo.systemUptime
        kept[home.id] = mine
    }

    private func ended(_ id: AgentHome.ID) {
        guard var mine = kept[id] else { return }
        mine.session = nil
        mine.failures += 1
        mine.endedAt = ProcessInfo.processInfo.systemUptime
        kept[id] = mine
        resting?.cancel()
    }

    private func keepAwake(_ isOn: Bool) {
        if isOn, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Running agents' heartbeats")
        } else if !isOn, let running = activity {
            ProcessInfo.processInfo.endActivity(running)
            activity = nil
        }
    }
}
