import Foundation
@testable import Oppi
import Testing

struct HeartbeatTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)
    private static let since = now.addingTimeInterval(-7200)

    private func record(by token: String?, beat: TimeInterval = 30, tick: TimeInterval = 60, every: Int = 55) -> HeartbeatRecord {
        let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        return HeartbeatRecord(
            lock: token.map { .init(token: "\($0)@abc", title: "Ada · 1234", beatAt: Self.now.addingTimeInterval(-beat).formatted(format), since: Self.since.formatted(format), every: every) },
            tickedAt: Self.now.addingTimeInterval(-tick)
        )
    }

    private func looks(_ rule: HeartbeatRule, _ step: HeartbeatRule.Step, _ state: HeartbeatState, _ why: Comment, at line: SourceLocation = #_sourceLocation) {
        let found = rule.step(at: Self.now)
        #expect(found.0 == step && found.1 == state, why, sourceLocation: line)
    }

    @Test func offEndsItsOwnSessionAndNoOther() {
        looks(.init(isOn: false, session: "mine", record: record(by: "mine")), .stop, .off, "on, then turned off")
        looks(.init(isOn: false, record: record(by: "theirs")), .none, .off, "one in a terminal is the operator's")
    }

    @Test func onStartsOneOnlyWhenNothingElseBeats() {
        looks(.init(isOn: true, record: record(by: nil)), .start, .starting, "no lock")
        looks(.init(isOn: true, record: record(by: "theirs", beat: 200)), .start, .starting, "a lock whose beat stopped")
        looks(.init(isOn: true, record: record(by: "theirs")), .none, .elsewhere("Ada · 1234"), "running in a terminal")
        looks(.init(isOn: true, record: record(by: "theirs", beat: 9000), sinceBeat: 89), .none, .elsewhere("Ada · 1234"), "the Mac just woke, and the terminal's next beat isn't due yet")
        looks(.init(isOn: true, record: record(by: "theirs", beat: 9000), sinceBeat: 91), .start, .starting, "it never came")
        looks(.init(isOn: true, lastSession: "mine", record: record(by: "mine")), .none, .restarting, "its own, killed with a fresh lock left behind")
    }

    @Test func aSessionWorksOnlyWhileItBeatsAndTicks() {
        looks(.init(isOn: true, session: "mine", record: record(by: "mine", beat: 180, tick: 420)), .none, .working(since: Self.since), "the plugin counts both limits as fresh")
        looks(.init(isOn: true, session: "mine", record: record(by: "mine", beat: 181)), .none, .starting, "past the beat limit")
        looks(.init(isOn: true, session: "mine", record: record(by: "mine", tick: 421)), .none, .starting, "past the tick limit")
        looks(.init(isOn: true, session: "mine", record: record(by: "mine"), quietFor: 999), .none, .working(since: Self.since), "both fresh")
        looks(.init(isOn: true, everyMinutes: 15, session: "mine", record: record(by: "mine")), .retime, .working(since: Self.since), "its interval changed in Settings")
        looks(.init(isOn: true, session: "mine", record: record(by: "mine", tick: 500), quietFor: 60), .none, .starting, "beating, its ticks failing")
        looks(.init(isOn: true, session: "mine", record: record(by: "mine", tick: 500), quietFor: 241), .none, .stuck, "for too long")
        looks(.init(isOn: true, session: "mine", record: record(by: nil), quietFor: 241), .none, .stuck, "turned off by hand in its window")
        looks(.init(isOn: true, session: "mine", record: record(by: "theirs"), quietFor: 241), .none, .stuck, "another took the lock")
    }

    @Test func oneThatKeepsEndingWaitsLongerEachTimeAndNeverOverFiveMinutes() {
        func after(_ failures: Int, _ ago: TimeInterval) -> HeartbeatRule {
            .init(isOn: true, record: record(by: nil), failures: failures, problem: "claude isn't installed", endedAgo: ago)
        }
        looks(after(1, 4), .none, .restarting, "the first, too soon")
        looks(after(1, 5), .start, .starting, "the first")
        looks(after(3, 19), .none, .failing("claude isn't installed"), "the third, too soon, now with why")
        looks(after(3, 20), .start, .failing("claude isn't installed"), "the third")
        looks(after(40, 301), .start, .failing("claude isn't installed"), "however many")
    }

    @Test func checksTickOnceAMinuteAndStandAsideForAClaudeSession() {
        func looks(_ rule: ChecksRule, _ isDue: Bool, _ state: HeartbeatState, _ why: Comment, at line: SourceLocation = #_sourceLocation) {
            let found = rule.step(at: Self.now)
            #expect(found.isDue == isDue && found.1 == state, why, sourceLocation: line)
        }
        looks(.init(record: record(by: nil)), true, .starting, "just turned on")
        looks(.init(record: record(by: nil), sinceTick: 59, hasWorked: true), false, .checking, "ticked a moment ago")
        looks(.init(record: record(by: nil, tick: 30000), sinceTick: 60, hasWorked: true), true, .checking, "after a night's sleep, with no error")
        looks(.init(record: record(by: "theirs")), false, .elsewhere("Ada · 1234"), "a session in a terminal does it all")
        looks(.init(record: record(by: "theirs", beat: 200), hasWorked: true), true, .checking, "that session is gone")
        looks(.init(record: record(by: "theirs", beat: 9000), sinceBeat: 89), false, .elsewhere("Ada · 1234"), "the Mac just woke, and that session's next beat isn't due yet")
        looks(.init(record: record(by: "mine"), lastSession: "mine"), true, .starting, "a lock its own session left behind")
        looks(.init(record: record(by: nil), sinceTick: 60, hasWorked: true, failures: 3, problem: "no Bun"), true, .failing("no Bun"), "failing, and still trying")
    }

    @Test(.timeLimit(.minutes(1))) @MainActor func checksNeverOverlapAndSayTheyAreOffOnlyOnceTheLastTickIsDone() async throws {
        var log: [String] = []
        var release: CheckedContinuation<Void, Never>?
        let checks = try HeartbeatChecks(home: Fixture().home) {
            log.append("tick")
            await withCheckedContinuation { release = $0 }
            log.append("done")
        } off: {
            log.append("off")
        } changed: {}

        #expect(checks.look(HeartbeatRecord(), lastSession: nil, uptime: 1000) == .starting)
        while release == nil { await Task.yield() }
        #expect(checks.look(HeartbeatRecord(), lastSession: nil, uptime: 2000) == .starting)
        async let ended: Void = checks.end()
        async let quit: Void = checks.end()
        await Task.yield()
        release?.resume()
        _ = await (ended, quit)
        #expect(log == ["tick", "done", "off"])
    }

    @Test func readsWhatThePluginWritesAndNothingFromAnythingElse() throws {
        let fixture = try Fixture()
        #expect(HeartbeatRecord.read(fixture.home) == HeartbeatRecord())
        try fixture.write(".state/live/heartbeat/runner.json", #"{"token":"id@x","session":"id","title":"Ada","since":"","beatAt":"2027-01-15T08:00:00.000Z","every":55}"#)
        try fixture.write(".state/cache/heartbeat.json", #"{"tickedAt":"2027-01-15T16:00:00+08:00","runner":null}"#)
        let read = HeartbeatRecord.read(fixture.home)
        #expect(read.lock?.isHeld(by: "id") == true)
        #expect(read.tickedAt == Self.now)
        #expect(read.hasBeat(at: Self.now) && read.hasTicked(at: Self.now))
        try fixture.write(".state/live/heartbeat/runner.json", "[]")
        #expect(HeartbeatRecord.read(fixture.home).lock == nil)
    }

    @Test @MainActor func theCommandDropsApiKeysAndTurnsTheHeartbeatOn() async throws {
        let line = HeartbeatSession.command(everyMinutes: 30, launcher: "agent", id: "abc")
        let ran = try await Subprocess.run("/bin/zsh", ["-c", "agent() { print -r -- \"$ANTHROPIC_API_KEY|$@\"; }; \(line)"], environment: ["ANTHROPIC_API_KEY": "key"])
        #expect(ran.output == "|--session-id abc -- /heartbeat 30m\n")
    }

    @Test func anAgentSavedBeforeHeartbeatsStillReads() throws {
        let old = #"{"homes":[{"id":"\#(UUID().uuidString)","folder":"file:///a/"}],"workstation":"rex"}"#
        let read = try JSONDecoder().decode(Configuration.self, from: Data(old.utf8))
        #expect(read.homes.first?.heartbeat == nil && read.workstation == .rex)
    }

    @Test func codexIsSavedSoThatAnOlderOppiReadsItAsChecks() throws {
        struct Older: Decodable {
            enum Engine: String, Decodable { case claude, checks }
            let isOn: Bool
            let everyMinutes: Int
            let engine: Engine
        }
        for (engine, older) in [(HeartbeatSettings.Engine.claude, Older.Engine.claude), (.codex, .checks), (.checks, .checks)] {
            let saved = try JSONEncoder().encode(HeartbeatSettings(isOn: true, everyMinutes: 30, engine: engine))
            #expect(try JSONDecoder().decode(HeartbeatSettings.self, from: saved).engine == engine)
            #expect(try JSONDecoder().decode(Older.self, from: saved).engine == older)
        }
        let fromOlder = #"{"isOn":true,"everyMinutes":55,"engine":"checks"}"#
        #expect(try JSONDecoder().decode(HeartbeatSettings.self, from: Data(fromOlder.utf8)).engine == .checks)
        let fromNewer = #"{"isOn":true,"everyMinutes":55,"engine":"checks","runner":"another"}"#
        #expect(try JSONDecoder().decode(HeartbeatSettings.self, from: Data(fromNewer.utf8)).engine == .checks)
        var switched = HeartbeatSettings(engine: .codex)
        switched.engine = .checks
        #expect(switched == HeartbeatSettings(engine: .checks))
    }

    @Test @MainActor func codexRunsThePluginsOwnRunner() async throws {
        let plugin = Plugin(folder: URL(filePath: "/it's/plugin"), bun: "/bin/echo")
        let line = HeartbeatSession.command(everyMinutes: 30, plugin: plugin, id: "abc")
        let ran = try await Subprocess.run("/bin/zsh", ["-c", line])
        #expect(ran.output == "--config=/it's/plugin/bunfig.toml --no-env-file /it's/plugin/src/cli.ts heartbeat run --engine=codex --every=30m --id=abc\n")
    }

    @Test(.timeLimit(.minutes(1))) @MainActor func endingCodexsRunnerIsAControlC() async throws {
        let fixture = try Fixture()
        let script = """
        trap 'rm .state/live/heartbeat/runner.json; exit 0' INT
        echo '{"token":"mine@1","title":"Ada","beatAt":""}' > .state/live/heartbeat/runner.json
        while true; do sleep 0.1; done
        """
        try fixture.write(".state/live/heartbeat/heard", "")
        let open = HeartbeatSession(
            home: fixture.home, id: "mine", engine: .codex, command: script,
            environment: ["PATH": "/usr/bin:/bin", "HOME": fixture.outside.path]
        ) {}
        for _ in 0 ..< 50 where HeartbeatRecord.read(fixture.home).lock == nil { try await Task.sleep(for: .milliseconds(100)) }
        #expect(HeartbeatRecord.read(fixture.home).lock?.isHeld(by: "mine") == true)
        await open.end()
        #expect(HeartbeatRecord.read(fixture.home).lock == nil)
        #expect(!open.isRunning)
    }

    @Test @MainActor func anotherEngineStartsWithoutTheLastOnesFailures() {
        var kept = Heartbeats.Kept()
        kept.use(.codex)
        for _ in 1 ... 3 { kept.fail("codex isn't installed") }
        kept.use(.codex)
        #expect(kept.failures == 3 && kept.problem == "codex isn't installed", "the same engine waits on")
        kept.use(.claude)
        #expect(kept.failures == 0 && kept.problem.isEmpty && kept.endedAt == -.infinity)
    }

    @Test @MainActor func aRestartShowsTheMomentItIsPressed() throws {
        let id = UUID()
        let defaults = try #require(UserDefaults(suiteName: "one.agentlayer.oppi.tests.\(id)"))
        let heartbeats = Heartbeats(agents: Agents(defaults: defaults), states: [id: .working(since: nil)])
        heartbeats.restart(id)
        #expect(heartbeats.states[id] == .restarting)
    }

    /// A stand-in for the agent's session: it takes the lock, and does what it is told as the real one does.
    @MainActor
    private func session(_ fixture: Fixture, listens: Bool = true, ended: @escaping () -> Void = {}) throws -> HeartbeatSession {
        try fixture.write(".state/live/heartbeat/heard", "")
        let script = """
        \(listens ? "" : "trap '' HUP TERM INT;") echo '{"token":"mine@1","title":"Ada","beatAt":""}' > .state/live/heartbeat/runner.json
        while \(listens ? "read -r line" : "sleep 1"); do
          echo "$line" >> .state/live/heartbeat/heard
          case "$line" in
            "/heartbeat off") rm .state/live/heartbeat/runner.json ;;
            /exit) exit 0 ;;
          esac
        done
        """
        return HeartbeatSession(home: fixture.home, id: "mine", engine: .claude, command: script, environment: ["PATH": "/usr/bin:/bin", "HOME": fixture.outside.path], ended: ended)
    }

    @Test(.timeLimit(.minutes(1))) @MainActor func endingOneTurnsTheHeartbeatOffAndThenLeaves() async throws {
        let fixture = try Fixture()
        var ends = 0
        let open = try session(fixture) { ends += 1 }
        #expect(open.isRunning)
        for _ in 0 ..< 50 where HeartbeatRecord.read(fixture.home).lock == nil { try await Task.sleep(for: .milliseconds(100)) }
        #expect(HeartbeatRecord.read(fixture.home).lock?.isHeld(by: "mine") == true)
        async let restart: Void = open.end()
        async let quit: Void = open.end()
        _ = await (restart, quit)
        #expect(HeartbeatRecord.read(fixture.home).lock == nil)
        #expect(!open.isRunning && ends == 1)
        let heard = try String(contentsOf: fixture.home.folder.appending(path: ".state/live/heartbeat/heard"), encoding: .utf8)
        #expect(heard == "/heartbeat off\n/exit\n")
    }

    @Test(.timeLimit(.minutes(1))) @MainActor func oneThatWontListenIsEndedAnyway() async throws {
        let open = try session(Fixture(), listens: false)
        await open.end()
        #expect(!open.isRunning, "the app quits as soon as this returns")
    }
}
