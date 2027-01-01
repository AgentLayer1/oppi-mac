import Foundation

/// What the operator chose for one agent's heartbeat.
struct HeartbeatSettings: Codable, Hashable, Sendable {
    /// What runs it: a session of Claude's or Codex's (`HeartbeatSession`), or no AI at all (`HeartbeatChecks`).
    enum Engine: String, CaseIterable, Sendable {
        case claude, codex, checks

        var title: String {
            switch self {
            case .claude: "Claude"
            case .codex: "Codex"
            case .checks: "Checks only"
            }
        }

        var summary: String {
            switch self {
            case .claude: "Runs every job, in a Claude session of its own, on the account you're signed in with."
            case .codex: "Runs every job with Codex, on your ChatGPT plan. Web news needs a search key."
            case .checks: "Runs reminders and checks, with no AI. Briefs, task suggestions and brain refreshes need Claude or Codex."
            }
        }
    }

    static let defaultInterval = 55
    static let intervals = [15, 30, defaultInterval, 120]

    var isOn: Bool
    var everyMinutes: Int
    /// An older Oppi loses its whole list of agents over an engine it doesn't know, so it reads any but Claude as checks
    /// only, and `runner` names the one that was meant.
    private var saved: String
    private var runner: String?

    private enum CodingKeys: String, CodingKey {
        case isOn, everyMinutes, runner
        case saved = "engine"
    }

    init(isOn: Bool = false, everyMinutes: Int = Self.defaultInterval, engine: Engine = .claude) {
        self.isOn = isOn
        self.everyMinutes = everyMinutes
        saved = ""
        self.engine = engine
    }

    var engine: Engine {
        get {
            switch (saved, runner) {
            case (Engine.claude.rawValue, _): .claude
            case (_, Engine.codex.rawValue): .codex
            default: .checks
            }
        }
        set {
            saved = (newValue == .claude ? Engine.claude : .checks).rawValue
            runner = newValue == .codex ? newValue.rawValue : nil
        }
    }
}

/// The plugin's record of who runs a home's heartbeat, and when it last ticked. Only the plugin writes either file.
struct HeartbeatRecord: Equatable, Sendable {
    struct Lock: Decodable, Equatable, Sendable {
        let token: String
        let title: String
        let beatAt: String
        /// When the session took the heartbeat.
        let since: String?
        /// Minutes between two looks for work.
        let every: Int?

        /// The plugin starts a runner's token with the id of the session that took it, and keeps it through a `/clear`.
        func isHeld(by session: String) -> Bool { token.hasPrefix(session) }
    }

    /// As the plugin judges them: a runner beats every minute, and ticks at least every five.
    static let beatLasts: TimeInterval = 3 * 60
    static let tickLasts: TimeInterval = 7 * 60

    var lock: Lock?
    var tickedAt: Date?

    static func read(_ home: AgentHome) -> HeartbeatRecord {
        struct View: Decodable { let tickedAt: String }
        func decode<Value: Decodable>(_ file: URL) -> Value? {
            (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
        }
        let view: View? = decode(home.heartbeatView)
        return HeartbeatRecord(lock: decode(home.runnerLock), tickedAt: view.flatMap { date($0.tickedAt) })
    }

    static func date(_ text: String) -> Date? {
        (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(text, strategy: .iso8601))
    }

    func hasBeat(at now: Date) -> Bool {
        lock.flatMap { Self.date($0.beatAt) }.map { now.timeIntervalSince($0) <= Self.beatLasts } ?? false
    }

    func hasTicked(at now: Date) -> Bool {
        tickedAt.map { now.timeIntervalSince($0) <= Self.tickLasts } ?? false
    }
}

enum HeartbeatState: Equatable, Sendable {
    case off
    case starting
    case working(since: Date?)
    /// Ticking with no AI, as asked.
    case checking
    /// Another session of the operator's holds it, by its title.
    case elsewhere(String)
    case restarting
    /// Several tries in a row went wrong, and why the last one did. It keeps trying.
    case failing(String)
    /// Its session is open but not beating.
    case stuck

    /// On its way up, so Settings looks again soon.
    var isChanging: Bool { [.starting, .restarting].contains(self) }

    var needsLook: Bool {
        if case .failing = self { true } else { self == .stuck }
    }
}

/// The one rule that keeps a heartbeat up: what the operator wants against what is there, looked at afresh each time.
/// Every duration counts awake time, so a sleeping Mac uses none of it.
struct HeartbeatRule {
    /// Retime tells the open session its new interval.
    enum Step: Equatable { case none, start, stop, retime }

    /// A session gets this long to start beating, or to beat again.
    static let patience: TimeInterval = 4 * 60
    /// A runner beats every minute, so after a sleep its lock looks dead until the next one.
    static let beatGap: TimeInterval = 90

    var isOn: Bool
    var everyMinutes = HeartbeatSettings.defaultInterval
    /// The session this app has open, if any.
    var session: String?
    /// The last one it opened, whose lock can outlive it by a few minutes.
    var lastSession: String?
    var record: HeartbeatRecord
    /// Since the open session started, or last worked.
    var quietFor: TimeInterval = 0
    /// Since anyone's beat was last seen fresh.
    var sinceBeat: TimeInterval = .infinity
    /// Tries that went wrong since one last worked, why the latest did, and how long ago.
    var failures = 0
    var problem = ""
    var endedAgo: TimeInterval = .infinity

    func step(at now: Date) -> (Step, HeartbeatState) {
        guard isOn else { return (session == nil ? .none : .stop, .off) }
        let isBeating = record.hasBeat(at: now)
        let isFailing = failures >= 3
        if let session {
            if isBeating, let lock = record.lock, lock.isHeld(by: session), record.hasTicked(at: now) {
                let since = lock.since.flatMap(HeartbeatRecord.date)
                return (lock.every == nil || lock.every == everyMinutes ? .none : .retime, .working(since: since))
            }
            return (.none, quietFor >= Self.patience ? .stuck : isFailing ? .failing(problem) : .starting)
        }
        if let lock = record.lock, isBeating || sinceBeat < Self.beatGap {
            return (.none, lastSession.map(lock.isHeld) == true ? .restarting : .elsewhere(lock.title))
        }
        let wait = failures == 0 ? 0 : min(5 * pow(2, Double(failures - 1)), 300)
        let isResting = endedAgo < wait
        return (isResting ? .none : .start, isFailing ? .failing(problem) : isResting ? .restarting : .starting)
    }
}
