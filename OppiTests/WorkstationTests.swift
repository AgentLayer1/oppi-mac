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
    /// What Oppi asks a scripted Rex for, `closedFor` tries before it answers, and the session it then shows.
    private func opened(_ sessions: String, by fixture: Fixture, closedFor tries: Int = 0) async throws -> (made: [[String]], shown: [String]) {
        let left = Mutex(tries)
        let shown = Mutex<[String]>([])
        let calls = Calls { arguments in
            guard arguments.contains("ls") else { return .said(#"{"session_id":"session:new","initial_windows":[]}"#) }
            let isClosed = left.withLock { count in
                count -= 1
                return count >= 0
            }
            return isClosed ? .refused("no Rex server is running") : .said(#"{"sessions":[\#(sessions)]}"#)
        }
        let launch = try fixture.launch()
        let rex = Rex(run: { await calls.take($1) }, open: { link in shown.withLock { $0.append(link.absoluteString) } }, bringForward: {})
        #expect(try await rex.openSession(launch) == "Opened in Rex.")
        return await (calls.made.filter { !$0.contains("ls") }, shown.withLock { $0 })
    }

    private func ada() throws -> Fixture {
        let fixture = try Fixture()
        try fixture.write(".state/cache/sidebar/data.json", #"{"name":"Ada","emoji":"⚙️"}"#)
        return fixture
    }

    @Test(arguments: [
        #"{"session_id":"session:notes","label":"Ada"},{"session_id":"session:own","label":"⚙️ Ada"}"#,
        #"{"session_id":"session:other","label":"⚙️ Ada notes"},{"session_id":"session:own","label":"\u2699 ada"}"#,
        #"{"session_id":"session:bare"},{"session_id":"session:own","label":"Ada"}"#,
        #"{"session_id":"session:other","label":"⚙️ A da"},{"session_id":"session:own","label":"⚙Ada"}"#,
    ])
    func opensATabInTheSessionNamedForTheAgent(_ sessions: String) async throws {
        let fixture = try ada()
        let (made, shown) = try await opened(sessions, by: fixture)
        #expect(made.count == 1)
        #expect(made.first?.prefix(4) == ["--autostart=false", "run", "-s", "session:own"])
        #expect(made.first?.contains(fixture.home.folder.path) == true, "the tab starts in the agent's folder")
        #expect(shown == ["rex://session/session:own"])
    }

    @Test func makesASessionNamedForTheAgentInItsFolderWhenThereIsNone() async throws {
        let fixture = try ada()
        let (made, shown) = try await opened(#"{"session_id":"session:x","label":"Nova"}"#, by: fixture)
        #expect(made.count == 1)
        #expect(made.first?.prefix(3) == ["--autostart=false", "new", "⚙️ Ada"])
        #expect(made.first?.contains(fixture.home.folder.path) == true)
        #expect(made.first?.suffix(3).prefix(2) == ["/bin/zsh", "-ilc"])
        #expect(shown == ["rex://session/session:new"])
    }

    @Test func aNameTooLongForALabelIsFoundAgainUnderTheOneItGot() async throws {
        let fixture = try Fixture()
        try fixture.write(".state/cache/sidebar/data.json", #"{"name":"\#(String(repeating: "a", count: 40))","emoji":"⚙️"}"#)
        let label = try #require(await opened("", by: fixture).made.first?[2])
        let (made, _) = try await opened(#"{"session_id":"session:own","label":"\#(label)"}"#, by: fixture)
        #expect(made.first?.prefix(4) == ["--autostart=false", "run", "-s", "session:own"])
    }

    @Test func aClosedRexIsGivenAMomentToAnswer() async throws {
        let (made, _) = try await opened(#"{"session_id":"session:own","label":"⚙️ Ada"}"#, by: ada(), closedFor: 3)
        #expect(made.first?.contains("session:own") == true)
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

    @Test func anAnswerOnTheClipboardIsCopiedButNotCountedAsGiven() async throws {
        let fixture = try Fixture()
        let launch = try SessionLaunch(home: fixture.home, prompt: "yes", launcher: "claude", title: "x", resuming: UUID(), folder: fixture.prompts)
        let copied = Mutex("")
        await #expect(throws: Refusal.self) { try await Clipboard(copy: { text in copied.withLock { $0 = text } }).openSession(launch) }
        #expect(copied.withLock { $0 }.contains("--resume"))
    }
}
