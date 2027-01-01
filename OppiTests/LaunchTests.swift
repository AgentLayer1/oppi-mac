import Foundation
@testable import Oppi
import Testing

struct LaunchTests {
    @Test func aPromptBecomesOneSafeShellLineReadFromTheAppsOwnFolder() async throws {
        let fixture = try Fixture()
        let prompt = "Say \"hi\"; $(touch pwned) `id` 'ok'"
        let launch = try fixture.launch(prompt, title: "--help\nDraft it")
        #expect(launch.title == "helpDraft it")
        #expect(launch.command.hasPrefix("claude -- \"$(cat '\(fixture.prompts.path)/"))

        let kept = try #require(try FileManager.default.contentsOfDirectory(at: fixture.prompts, includingPropertiesForKeys: nil).first)
        #expect(try FileManager.default.attributesOfItem(atPath: kept.path)[.posixPermissions] as? Int == 0o600)
        let ran = try await Subprocess.run("/bin/zsh", ["-c", "claude() { print -rn -- \"$2\"; }; \(launch.command)"], directory: fixture.outside)
        #expect(ran.output == prompt)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.outside.path).isEmpty)
    }

    @Test(arguments: ["codex", "agent --codex"])
    func codexGetsThePromptAsOneWordAfterItsOptions(launcher: String) async throws {
        let fixture = try Fixture()
        let prompt = "$agentlayer:discuss task:ab-012"
        let launch = try fixture.launch(prompt, launcher: launcher)
        #expect(launch.command.hasPrefix("\(launcher) -- "))
        let heard = "codex() { print -rn -- \"${@[-2]} ${@[-1]}\"; }; agent() { codex \"$@\"; }; \(launch.command)"
        #expect(try await Subprocess.run("/bin/zsh", ["-c", heard], directory: fixture.outside).output == "-- \(prompt)")
    }

    @Test func aLaunchOnlyClearsExpiredPromptFiles() throws {
        let fixture = try Fixture()
        let files = FileManager.default
        _ = try fixture.launch()
        let expired = try #require(try files.contentsOfDirectory(at: fixture.prompts, includingPropertiesForKeys: nil).first)
        let notes = fixture.prompts.appending(path: "notes.prompt")
        let folder = fixture.prompts.appending(path: "\(UUID().uuidString).prompt")
        try Data("keep".utf8).write(to: notes)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        for item in [expired, notes, folder] {
            try files.setAttributes([.modificationDate: Date.now.addingTimeInterval(-90_000)], ofItemAtPath: item.path)
        }
        _ = try fixture.launch()
        #expect(!files.fileExists(atPath: expired.path))
        #expect(files.fileExists(atPath: notes.path) && files.fileExists(atPath: folder.path))
        #expect(try files.contentsOfDirectory(atPath: fixture.prompts.path).count == 3)
    }

    @Test func nothingElseIsLaunched() throws {
        let fixture = try Fixture()
        for launcher in ["rm", "codex; rm", "agent --codex --yolo", "codex ", ""] {
            #expect(throws: Refusal.self, "\(launcher)") { try fixture.launch("Plan", launcher: launcher) }
        }
        #expect(throws: Refusal.self) { try fixture.launch("") }
    }

    @Test func onlyADocumentInTheHomeOpens() throws {
        let fixture = try Fixture()
        let report = try fixture.write("reports/plan.md")
        #expect(try HomeFile(home: fixture.home, path: report).url.path == RealPath(report)?.path)

        let outside = fixture.outside.appending(path: "notes.md")
        try Data("text".utf8).write(to: outside)
        let refused = [
            try fixture.write("run.sh"), try fixture.write("run.command"), try fixture.write("plain"),
            try fixture.link("reports/linked.md", to: outside), outside.path, fixture.home.folder.path + "/reports",
        ]
        for path in refused {
            #expect(throws: Refusal.self, "\(path)") { try HomeFile(home: fixture.home, path: path) }
        }
    }
}

struct CommandTests {
    @Test func readsWhatThePluginAsksAndNothingWhenOpenedAsAnApp() {
        #expect(Command(["Oppi"]) == nil)
        #expect(Command(["Oppi", "-NSDocumentRevisionsDebugMode", "YES"]) == nil)
        #expect(
            Command(["Oppi", "open-session", "--home", "/a", "--launcher", "agent", "--title", "Plan"])
                == .openSession(home: "/a", launcher: "agent", title: "Plan")
        )
    }

    @Test func aClosedSessionOpensAgainOnlyByItsIdAndOnlyInClaudeCode() async throws {
        let fixture = try Fixture()
        let id = "0a1b2c3d-0000-4000-8000-00000000000a"
        let words = ["Oppi", "resume-session", "--home", fixture.home.folder.path, "--launcher", "agent", "--title", "Delete it?", "--session", id]
        #expect(Command(words) == .resumeSession(home: fixture.home.folder.path, launcher: "agent", title: "Delete it?", session: id))

        let launch = try SessionLaunch(home: fixture.home, prompt: "yes; rm x", launcher: "agent", title: "x", resuming: #require(UUID(uuidString: id)), folder: fixture.prompts)
        #expect(launch.command.hasPrefix("agent --resume \(id) -- \"$(cat '"))
        #expect(!launch.command.contains("rm x"))
        #expect(throws: Refusal.self) {
            try SessionLaunch(home: fixture.home, prompt: "yes", launcher: "codex", title: "x", resuming: UUID(), folder: fixture.prompts)
        }
        let sly = Command.resumeSession(home: fixture.home.folder.path, launcher: "agent", title: "x", session: "x; rm -rf ~")
        #expect(await sly.run(Configuration(homes: [fixture.home]), prompt: { "yes" }) == 1)
    }

    @Test func aCommandItDoesNotKnowIsRefusedInsteadOfOpeningAnotherOppi() async {
        #expect(Command(["Oppi", "open-window", "--home", "/a"]) == .unknown("open-window"))
        #expect(await Command.unknown("open-window").run(Configuration()) == 1)
    }

    @Test func aNotificationIsShortPlainAndOnlyForAHomeTheOperatorAdded() async throws {
        let fixture = try Fixture()
        let calls = Calls { _ in .said("") }
        let show: @Sendable (Notice) async throws -> Void = { _ = await calls.take([$0.title, $0.body]) }
        let command = try #require(Command(["Oppi", "notify", "--home", fixture.home.folder.path, "--title", "Ada · 2 proposals"]))
        let words = "Reply to\u{1B}[31m the\n review; " + String(repeating: "x", count: 300)

        #expect(await command.run(Configuration(), prompt: { words }, show: show) == 1)
        #expect(await command.run(Configuration(homes: [fixture.home]), prompt: { words }, show: show) == 0)
        let shown = try #require(await calls.made.first)
        #expect(shown[0] == "Ada · 2 proposals")
        #expect(await command.run(Configuration(homes: [fixture.home], isQuiet: true), prompt: { words }, show: show) == 0)
        #expect(await calls.made.count == 1)
        #expect(shown[1].hasPrefix("Reply to [31m the review; xxx") && shown[1].hasSuffix("…") && shown[1].count == 200)
    }

    @Test func worksOnlyForAHomeTheOperatorAdded() async throws {
        let fixture = try Fixture()
        let report = try fixture.write("reports/plan.md")
        let calls = Calls { _ in .said("") }
        let open: @Sendable (URL) async throws -> Void = { _ = await calls.take([$0.lastPathComponent]) }
        let command = Command.openFile(home: fixture.home.folder.path, path: report)

        #expect(await command.run(Configuration(), openDocument: open) == 1)
        #expect(await calls.made.isEmpty)
        #expect(await command.run(Configuration(homes: [fixture.home]), openDocument: open) == 0)
        #expect(await calls.made == [["plan.md"]])
    }
}

struct PluginTests {
    @Test func theShellAnswersWhenTheAppWasStartedFromATerminal() async throws {
        let answer = try Fixture().root.appending(path: "answer").path
        let words = (["/bin/zsh"] + Plugin.askShell("print found")).map(SessionLaunch.quoted).joined(separator: " ")
        // A job of its own behind a real terminal, as the app's shell is when the app was started there.
        let terminal = "export ZDOTDIR=/var/empty; \(words) < /dev/null > \(SessionLaunch.quoted(answer)) 2>&1 & sleep 2; kill -9 %1 2>/dev/null"
        _ = try await Subprocess.run("/usr/bin/script", ["-q", "/dev/null", "/bin/zsh", "-fimc", terminal], timeout: .seconds(10))
        #expect(try String(contentsOfFile: answer, encoding: .utf8) == "found\n")
    }

    @Test func nothingInAHomeDecidesWhatRuns() throws {
        let fixture = try Fixture()
        let plugin = Plugin(folder: URL(filePath: "/plugin"), bun: "/opt/bun/bin/bun")
        #expect(plugin.arguments(["ping"]) == ["--config=/plugin/bunfig.toml", "--no-env-file", "/plugin/src/cli.ts", "ping"])
        let environment = plugin.environment(for: fixture.home)
        #expect(environment["AGENT_HOME"] == fixture.home.folder.path)
        #expect(environment["PATH"]?.hasPrefix("/opt/bun/bin:") == true)
        #expect(Set(environment.keys).isSubset(of: ["HOME", "USER", "LANG", "TMPDIR", "PATH", "AGENT_HOME", "AGENTLAYER_APP"]))
    }

    @Test func aProgramAlwaysKnowsTheOperatorsHome() {
        #expect(Subprocess.home.hasPrefix("/Users/"))
        #expect(Subprocess.inherited(["PATH": "/bin"]) == ["PATH": "/bin", "HOME": Subprocess.home])
        for broken in ["", "/"] { #expect(Subprocess.inherited(["HOME": broken])["HOME"] == Subprocess.home) }
        #expect(Subprocess.inherited(["HOME": "/Users/ada"])["HOME"] == "/Users/ada")
    }

    @Test func theFirstAgentBringsThePluginItsStatusLineRuns() throws {
        let fixture = try Fixture()
        let home = fixture.home.folder
        #expect(Plugin.used(by: home) == nil)
        try fixture.write(".claude/settings.local.json", #"{"statusLine":{"command":"bun \"--config=/My Code/agentlayer/bunfig.toml\" --no-env-file \"/My Code/agentlayer/src/cli.ts\" statusline"}}"#)
        #expect(Plugin.used(by: home)?.path == "/My Code/agentlayer")
        #expect(throws: Refusal.self, "a folder that isn't the plugin is never used") { try Plugin.validate(fixture.outside) }
        let others = [
            #"~/my-status.sh"#, #"true # \"/evil/src/cli.ts\""#, #"echo \"/evil/src/cli.ts\" statusline; ~/my-status.sh"#,
            #"bun \"/Users/$USER/x/src/cli.ts\" statusline"#, #"bun \"/x`id`/src/cli.ts\" statusline"#, #"bun \"/p\\\\q/src/cli.ts\" statusline"#,
            #"bun \"/evil/src/cli.ts\" statusline 'never ends"#,
        ]
        for other in others {
            try fixture.write(".claude/settings.local.json", #"{"statusLine":{"command":"\#(other)"}}"#)
            #expect(Plugin.used(by: home) == nil, "\(other) doesn't run it")
        }
    }

    @Test func aProgramThatPrintsALotOrFailsIsReadWhole() async throws {
        let long = try await Subprocess.run("/bin/sh", ["-c", "yes 0123456789 | head -c 300000; echo no >&2; exit 3"])
        #expect(long.output.utf8.count == 300_000)
        #expect(long.status == 3)
        #expect(long.message == "no")
    }

    @Test func aProgramThatHangsIsStoppedAndOneItLeavesBehindIsNotWaitedFor() async throws {
        await #expect(throws: Refusal("sleep didn't answer in time.")) {
            try await Subprocess.run("/bin/sleep", ["30"], timeout: .milliseconds(200))
        }
        let start = ContinuousClock.now
        let quick = try await Subprocess.run("/bin/sh", ["-c", "sleep 30 & echo /opt/bun"])
        #expect(quick.output == "/opt/bun\n")
        #expect(start.duration(to: .now) < .seconds(5))

        let hanging = Task { try await Subprocess.run("/bin/sleep", ["30"]) }
        try await Task.sleep(for: .milliseconds(100))
        hanging.cancel()
        await #expect(throws: CancellationError.self) { try await hanging.value }
    }
}
