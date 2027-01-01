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
    /// Something changed since the last look began, so the next one doesn't wait.
    @ObservationIgnored private var isDue = false
    @ObservationIgnored private var isEnding = false
    /// Those the operator is restarting, which no look touches until the old session is gone.
    @ObservationIgnored private var restarting: Set<AgentHome.ID> = []
    /// Keeps macOS from slowing the app, and the sessions it holds, while any heartbeat is on.
    @ObservationIgnored private var activity: (any NSObjectProtocol)?

    /// Every time here is awake time, which stands still while the Mac sleeps.
    struct Kept {
        var engine = HeartbeatSettings.Engine.claude
        var session: HeartbeatSession?
        /// Set while this home ticks with no AI.
        var checks: HeartbeatChecks?
        var lastSession: String?
        var failures = 0
        /// Why the last try failed.
        var problem = ""
        var workedAt = ProcessInfo.processInfo.systemUptime
        var beatAt = ProcessInfo.processInfo.systemUptime
        var endedAt = -TimeInterval.infinity

        mutating func fail(_ why: String) {
            session = nil
            failures += 1
            problem = why
            endedAt = ProcessInfo.processInfo.systemUptime
        }

        /// What one engine failed at says nothing about the next, which starts without the wait.
        mutating func use(_ other: HeartbeatSettings.Engine) {
            guard engine != other else { return }
            engine = other
            failures = 0
            problem = ""
            endedAt = -.infinity
        }
    }

    init(agents: Agents, states: [AgentHome.ID: HeartbeatState] = [:]) {
        self.agents = agents
        self.states = states
    }

    /// Whether any heartbeat needs the operator to look.
    var needsLook: Bool { states.values.contains(where: \.needsLook) }
    /// The agents whose heartbeat this app runs, one just removed from Settings included.
    var running: [AgentHome] {
        kept.compactMap { id, mine in
            if case .elsewhere = states[id] { nil } else { mine.session?.home ?? mine.checks?.home }
        }
    }

    func start() {
        watchSettings()
        Task {
            while !isEnding {
                isDue = false
                await look()
                guard !isDue else { continue }
                // Settings says "Starting" until the next look, so that one comes soon.
                let isChanging = states.values.contains(where: \.isChanging)
                // Even with every one off: a lock seen beating lately is what keeps one just turned on from taking it over.
                let wait: Duration = isChanging ? .seconds(3) : .seconds(30)
                let rest = Task { try await Task.sleep(for: wait, tolerance: wait / 3) }
                resting = rest
                _ = await rest.result
            }
        }
    }

    /// Ends the session, which takes a few seconds, and lets the rule open a fresh one.
    func restart(_ id: AgentHome.ID) {
        guard restarting.insert(id).inserted else { return }
        show(.restarting, for: id)
        Task {
            await kept[id]?.session?.end()
            kept[id]?.failures = 0
            restarting.remove(id)
            wake()
        }
    }

    func show(_ page: AgentPage) {
        kept[page.id]?.session?.show(title: page.label.name)
    }

    /// Turns every heartbeat this app runs off, all at once.
    func endAll() async {
        isEnding = true
        wake()
        await withTaskGroup { group in
            for session in kept.values.compactMap(\.session) {
                group.addTask { await session.end() }
            }
            for checks in kept.values.compactMap(\.checks) {
                group.addTask { await checks.end() }
            }
        }
    }

    private func wake() {
        isDue = true
        resting?.cancel()
    }

    private func watchSettings() {
        withObservationTracking { _ = agents.configuration } onChange: { [weak self] in
            Task { @MainActor in
                self?.wake()
                self?.watchSettings()
            }
        }
    }

    /// The home as it is wanted now. A look takes a while, and Settings can change under it.
    private func wanted(_ id: AgentHome.ID) -> AgentHome? {
        agents.configuration.homes.first { $0.id == id }
    }

    private func look() async {
        for id in kept.keys where wanted(id) == nil {
            await kept[id]?.session?.end()
            await kept[id]?.checks?.end()
            kept[id] = nil
            states[id] = nil
        }
        for id in agents.configuration.homes.map(\.id) where !isEnding && !restarting.contains(id) {
            if let home = wanted(id) { await look(at: home) }
        }
        keepAwake(agents.configuration.homes.contains { $0.heartbeat?.isOn == true })
    }

    private func look(at home: AgentHome) async {
        let settings = home.heartbeat ?? HeartbeatSettings()
        let record = HeartbeatRecord.read(home)
        let uptime = ProcessInfo.processInfo.systemUptime
        let runsChecks = settings.isOn && settings.engine == .checks
        if !runsChecks, let checks = kept[home.id]?.checks {
            await checks.end()
            kept[home.id]?.checks = nil
        }
        var mine = kept[home.id] ?? Kept()
        mine.use(settings.engine)
        if record.hasBeat(at: .now) { mine.beatAt = uptime }
        // A session left from before is ended first, below.
        if runsChecks, mine.session == nil {
            let checks = mine.checks ?? checks(for: home)
            mine.checks = checks
            kept[home.id] = mine
            show(checks.look(record, lastSession: mine.lastSession, sinceBeat: uptime - mine.beatAt, uptime: uptime), for: home.id)
            return
        }
        // One that runs on the other engine is ended like one turned off, and the next look opens the one that's wanted.
        let isOther = mine.session.map { $0.engine != settings.engine } ?? false
        let rule = HeartbeatRule(
            isOn: settings.isOn && !isOther,
            everyMinutes: settings.everyMinutes,
            session: mine.session?.id,
            lastSession: mine.lastSession,
            record: record,
            quietFor: uptime - mine.workedAt,
            sinceBeat: uptime - mine.beatAt,
            failures: mine.failures,
            problem: mine.problem,
            endedAgo: uptime - mine.endedAt
        )
        let (step, state) = rule.step(at: .now)
        if case .working = state {
            mine.workedAt = uptime
            mine.failures = 0
        }
        kept[home.id] = mine
        show(state, for: home.id)
        switch step {
        case .none:
            break
        case .start:
            await open(home, settings)
        case .stop:
            await mine.session?.end()
            kept[home.id]?.failures = 0
        case .retime:
            await mine.session?.check(every: settings.everyMinutes)
            kept[home.id]?.failures = 0
        }
    }

    private func show(_ state: HeartbeatState, for id: AgentHome.ID) {
        if states[id] != state { states[id] = state }
    }

    private func checks(for home: AgentHome) -> HeartbeatChecks {
        var checked: (folder: URL, version: Date?)?
        return HeartbeatChecks(home: home) { [agents] in
            let plugin = try await agents.plugin()
            let version = plugin.version
            if checked?.folder != plugin.folder || checked?.version != version { try await plugin.check(home) }
            checked = (plugin.folder, version)
            try await plugin.tick(home)
        } off: { [agents] in
            try? await agents.plugin().turnOff(home)
        } changed: { [weak self] in
            self?.wake()
        }
    }

    private func open(_ home: AgentHome, _ settings: HeartbeatSettings) async {
        do {
            let plugin = try await agents.plugin()
            let found = try await plugin.check(home)
            guard !isEnding, wanted(home.id)?.heartbeat == home.heartbeat, kept[home.id]?.session == nil else { return }
            let id = UUID().uuidString.lowercased()
            let isCodex = settings.engine == .codex
            guard !isCodex || found.engines.contains(HeartbeatSettings.Engine.codex.rawValue) else {
                throw Refusal("This agent isn't set up for Codex, or its plugin is too old. Run its upgrade from Codex.")
            }
            let program = isCodex ? "codex" : found.launcher
            let command = isCodex
                ? HeartbeatSession.command(everyMinutes: settings.everyMinutes, plugin: plugin, id: id)
                : HeartbeatSession.command(everyMinutes: settings.everyMinutes, launcher: found.launcher, id: id)
            let session = HeartbeatSession(
                home: home, id: id, engine: settings.engine, command: command, environment: plugin.environment(for: home)
            ) { [weak self] in
                self?.kept[home.id]?.fail("Its session keeps ending. Check that \(program) starts in a terminal, in the agent's folder.")
                self?.wake()
            }
            guard session.isRunning else { throw Refusal("macOS didn't open a terminal for it.") }
            kept[home.id]?.session = session
            kept[home.id]?.lastSession = id
            kept[home.id]?.workedAt = ProcessInfo.processInfo.systemUptime
        } catch {
            kept[home.id]?.fail(error.localizedDescription)
        }
    }

    private func keepAwake(_ isOn: Bool) {
        if isOn, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Running agents' heartbeats")
            if agents.configuration.isQuiet != true {
                Task { await Notice.askPermission() }
            }
        } else if !isOn, let running = activity {
            ProcessInfo.processInfo.endActivity(running)
            activity = nil
        }
    }
}
