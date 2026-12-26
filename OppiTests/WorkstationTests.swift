import Foundation
import Synchronization
@testable import Oppi
import Testing

struct CmuxTests {
    private static let tree = #"{"active":{"window_ref":"window:1"},"windows":[]}"#

    private func opened(_ list: String, by fixture: Fixture) async throws -> [[String]] {
        let calls = Calls { arguments in
            if arguments.contains("tree") { return .said(Self.tree) }
            if arguments.contains("list") { return .said(list) }
            return .said(#"{"workspace_id":"W-new"}"#)
        }
        let launch = try fixture.launch()
        _ = try await Cmux(run: { await calls.take($1) }, bringForward: {}).openSession(launch)
        return await calls.made
    }

    @Test func opensInTheWorkspaceAtTheHomeTheSelectedOneFirst() async throws {
        let fixture = try Fixture()
        let folder = fixture.home.folder.path
        let made = try await opened(
            """
            {"workspaces":[{"id":"W-1","selected":true,"current_directory":"\(folder)/projects"},
            {"id":"W-2","selected":false,"current_directory":"\(folder)"},{"id":"W-3","selected":true,"current_directory":"\(folder)/"}]}
            """,
            by: fixture
        )
        #expect(made.last?.prefix(6) == ["new-surface", "--workspace", "W-3", "--working-directory", folder, "--focus"])
        #expect(!made.contains { $0.contains("create") })
    }

    @Test func makesAWorkspaceWhenTheHomeHasNoneInThatWindow() async throws {
        let fixture = try Fixture()
        try fixture.write(".state/cache/sidebar/data.json", #"{"name":"--Ada","emoji":"🌱"}"#)
        let made = try await opened(#"{"workspaces":[{"id":"W-1"}]}"#, by: fixture)
        #expect(made.contains(["--json", "workspace", "create", "--cwd", fixture.home.folder.path, "--name", "Ada", "--window", "window:1"]))
        #expect(made.last?.contains("W-new") == true)
    }

    @Test func aClosedCmuxIsOpenedAndGivenAMomentToAnswer() async throws {
        let fixture = try Fixture()
        let launch = try fixture.launch()
        let tries = Tries()
        let cmux = Cmux(run: { _, arguments in
            guard arguments.contains("tree") else { return .said(#"{"workspaces":[],"workspace_id":"W-new"}"#) }
            return await tries.next() < 3 ? .refused("cmux isn't running") : .said(Self.tree)
        }, bringForward: { await tries.opened() })
        #expect(try await cmux.openSession(launch) == "Opened in cmux.")
        #expect(await tries.wasOpenedFirst)
    }

    private actor Tries {
        private var count = 0
        private(set) var wasOpenedFirst = false
        func opened() { wasOpenedFirst = count == 0 }
        func next() -> Int { count += 1; return count }
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: Cmux.program), "cmux isn't installed")) func aRefusalSaysHowToLetOppiIn() async throws {
        let cmux = Cmux(run: { _, _ in .refused("Error: ERROR: Access denied - only processes started inside cmux can connect") }, bringForward: {})
        guard case let .denied(howToFix) = await cmux.check() else {
            Issue.record("cmux's refusal wasn't recognised")
            return
        }
        #expect(howToFix.contains("Socket Control Mode"))
    }
}

struct RexTests {
    @Test func aHomeKeepsItsOwnSessionAndGetsANewOneWhenThatIsGone() async throws {
        let fixture = try Fixture()
        let launch = try fixture.launch()
        let suite = "oppi-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let links = Links()

        func open(isThere: Bool) async throws -> [[String]] {
            let calls = Calls { arguments in
                if arguments.contains("inspect") { return isThere ? .said("{}") : .refused("no such session") }
                return .said(#"{"session_id":"session:\#(isThere ? "ignored" : "new")","initial_windows":[]}"#)
            }
            _ = try await Rex(run: { await calls.take($1) }, open: { await links.add($0) }, bringForward: {}, sessions: RexSessions(defaults: defaults)).openSession(launch)
            return await calls.made
        }

        let first = try await open(isThere: false)
        #expect(first.count == 1)
        #expect(first[0].prefix(3) == ["--autostart=false", "new", fixture.home.folder.lastPathComponent])
        #expect(first[0].suffix(4) == ["--", "/bin/zsh", "-ilc", launch.command])

        let second = try await open(isThere: true)
        #expect(second.last?.prefix(4) == ["--autostart=false", "run", "-s", "session:new"])

        _ = try await open(isThere: false)
        #expect(await links.opened.map(\.absoluteString) == Array(repeating: "rex://session/session:new", count: 3))
    }

    private actor Links {
        private(set) var opened: [URL] = []
        func add(_ url: URL) { opened.append(url) }
    }
}

struct ClipboardTests {
    @Test func theCopiedLineStartsTheSessionInItsHomeAndLeavesTheTerminalWhereItWas() async throws {
        let fixture = try Fixture()
        let launch = try fixture.launch()
        let copied = Mutex("")
        #expect(try await Clipboard(copy: { text in copied.withLock { $0 = text } }).openSession(launch).contains("copied"))
        let line = copied.withLock { $0 }
        let ran = try await Subprocess.run("/bin/zsh", ["-c", "cd / && claude() { pwd; print -r -- \"$2\"; }; \(line); pwd"])
        let folder = try #require(RealPath(fixture.home.folder.path)).path
        #expect(ran.output.split(separator: "\n").map(String.init).last == "/")
        #expect(ran.output.contains("Plan it"))
        #expect(RealPath(String(ran.output.split(separator: "\n")[0]))?.path == folder)
    }
}
