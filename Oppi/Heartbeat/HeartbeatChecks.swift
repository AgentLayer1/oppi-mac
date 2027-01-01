import Foundation

/// The heartbeat with no AI: the plugin's own tick, run about once a minute with nothing left open in between.
@MainActor
final class HeartbeatChecks {
    let home: AgentHome
    private let tick: @MainActor () async throws -> Void
    private let off: @MainActor () async -> Void
    /// Something changed, so the next look is worth having now.
    private let changed: @MainActor () -> Void
    private var ticking: Task<Void, Never>?
    private var tickedAt = -TimeInterval.infinity
    private var hasWorked = false
    private var failures = 0
    private var problem = ""

    init(
        home: AgentHome, tick: @escaping @MainActor () async throws -> Void, off: @escaping @MainActor () async -> Void,
        changed: @escaping @MainActor () -> Void
    ) {
        self.home = home
        self.tick = tick
        self.off = off
        self.changed = changed
    }

    /// Ticks when it is time, and says how it goes. `lastSession` is the session this app ended, whose lock can outlive it.
    func look(
        _ record: HeartbeatRecord, lastSession: String?, sinceBeat: TimeInterval = .infinity, uptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> HeartbeatState {
        let rule = ChecksRule(
            record: record,
            lastSession: lastSession,
            sinceBeat: sinceBeat,
            sinceTick: ticking == nil ? uptime - tickedAt : 0,
            hasWorked: hasWorked,
            failures: failures,
            problem: problem
        )
        let (isDue, state) = rule.step(at: .now)
        if isDue { start(uptime) }
        return state
    }

    private func start(_ uptime: TimeInterval) {
        tickedAt = uptime
        ticking = Task {
            do {
                try await tick()
                failures = 0
            } catch is CancellationError {
            } catch {
                failures += 1
                problem = error.localizedDescription
            }
            ticking = nil
            if !hasWorked, failures == 0 {
                hasWorked = true
                changed()
            }
        }
    }

    /// Switching engines and quitting can overlap. Let a tick finish posting its card before sending off once.
    func end() async { await shutdown.value }

    private lazy var shutdown = Task { @MainActor [self] in
        if let ticking {
            let deadline = Task {
                try await Task.sleep(for: .seconds(5))
                ticking.cancel()
            }
            await ticking.value
            deadline.cancel()
        }
        await off()
    }
}

/// When a heartbeat with no AI ticks, and what it shows. `sinceTick` counts awake time, so waking from sleep is no fault.
struct ChecksRule {
    /// The plugin reads ticks more than seven minutes apart as the Mac waking up, and then starts nothing for two.
    static let gap: TimeInterval = 60

    var record: HeartbeatRecord
    var lastSession: String?
    /// Since anyone's beat was last seen fresh.
    var sinceBeat: TimeInterval = .infinity
    var sinceTick: TimeInterval = .infinity
    var hasWorked = false
    var failures = 0
    var problem = ""

    func step(at now: Date) -> (isDue: Bool, HeartbeatState) {
        if let lock = record.lock, record.hasBeat(at: now) || sinceBeat < HeartbeatRule.beatGap, lastSession.map(lock.isHeld) != true {
            return (false, .elsewhere(lock.title))
        }
        return (sinceTick >= Self.gap, failures >= 3 ? .failing(problem) : hasWorked ? .checking : .starting)
    }
}
