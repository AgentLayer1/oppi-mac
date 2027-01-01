import Foundation

/// The agentlayer plugin's command line, run from the folder the operator chose.
struct Plugin: Sendable {
    static let protocolVersion = 1

    let folder: URL
    let bun: String

    /// How a click went, as the plugin says it.
    struct Answer: Decodable, Sendable {
        let status: String
        let line: String

        static func failed(_ line: String) -> Answer { Answer(status: "failed", line: line) }
    }

    /// What starts a session in a home, and what can run its heartbeat beside Claude.
    struct Found: Equatable, Sendable {
        let launcher: String
        let engines: [String]
    }

    private struct Ping: Decodable {
        let engines: [String]?
        let ok: Bool
        let home: String
        let launcher: String?
        let `protocol`: Int?
    }

    /// Bun obeys a `bunfig.toml` and a `.env` in the folder it starts in, which an agent can write. So it starts in the
    /// plugin's, reads the plugin's own settings file and loads no `.env`.
    func arguments(_ words: [String]) -> [String] {
        ["--config=\(folder.appending(path: "bunfig.toml").path)", "--no-env-file", folder.appending(path: "src/cli.ts").path] + words
    }

    func environment(for home: AgentHome) -> [String: String] {
        let own = Subprocess.inherited().filter { ["HOME", "USER", "LANG", "TMPDIR"].contains($0.key) }
        return own.merging([
            "PATH": "\(URL(filePath: bun).deletingLastPathComponent().path):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "AGENT_HOME": home.folder.path,
            "AGENTLAYER_APP": Bundle.main.executablePath ?? "",
        ]) { $1 }
    }

    func run(_ words: [String], in home: AgentHome, timeout: Duration = .seconds(30)) async throws -> ProcessResult {
        try await Subprocess.run(bun, arguments(words), environment: environment(for: home), directory: folder, timeout: timeout)
    }

    /// One heartbeat with no AI. The plugin gives a check 45 seconds, and what it found is posted after that.
    func tick(_ home: AgentHome) async throws {
        let result = try await run(["heartbeat", "tick", "--checks"], in: home, timeout: .seconds(90))
        // Its log goes the same way, so only the last line is the reason.
        guard result.isSuccess else { throw Refusal(result.message.split(separator: "\n").last.map(String.init) ?? "The plugin didn't tick.") }
    }

    /// Says those ticks stop on purpose, so no screen calls the heartbeat broken.
    func turnOff(_ home: AgentHome) async throws {
        _ = try await run(["heartbeat", "off"], in: home, timeout: .seconds(5))
    }

    /// Runs one line from a page's button. The plugin alone reads the line and refuses what its buttons don't say.
    func act(on line: String, in home: AgentHome) async -> Answer {
        do {
            let result = try await run(["workstations", "sidebar", "act", line], in: home)
            guard let answer = try? JSONDecoder().decode(Answer.self, from: Data(result.output.utf8)) else {
                return .failed(result.message.isEmpty ? "The plugin gave no answer." : result.message)
            }
            return answer
        } catch {
            return .failed("The plugin didn't answer: \(error.localizedDescription)")
        }
    }

    /// Checks that `home` is one of this plugin's homes and that both sides speak the same version, and says what starts
    /// Claude in it, `agent` when it has an account of its own, else `claude`, and the other engines it can run.
    @discardableResult
    func check(_ home: AgentHome) async throws -> Found {
        let result = try await run(["ping"], in: home)
        guard let ping = try? JSONDecoder().decode(Ping.self, from: Data(result.output.utf8)) else {
            throw Refusal("The plugin in \(folder.path) didn't answer. \(result.message)")
        }
        guard ping.ok, let asked = RealPath(home.folder.path), RealPath(ping.home) == asked else {
            throw Refusal("\(home.folder.path) isn't an agent's home.")
        }
        guard let version = ping.protocol else {
            throw Refusal("Oppi needs version 1.8.0 or later of the plugin. Update it, then try again.")
        }
        guard version == Self.protocolVersion else {
            throw Refusal(version > Self.protocolVersion ? "Update Oppi: the plugin is newer." : "Update the plugin: Oppi is newer.")
        }
        return Found(launcher: ping.launcher == "agent" ? "agent" : "claude", engines: ping.engines ?? [])
    }

    /// The sidebar page, built from the plugin's own files. Asking also brings the home's data up to date.
    func page(for home: AgentHome) async throws -> String {
        let result = try await run(["workstations", "sidebar", "page"], in: home)
        guard result.isSuccess, result.output.hasPrefix("<!doctype html>") else {
            throw Refusal("The plugin gave no page. \(result.message)")
        }
        return result.output
    }

    /// Changes with each release of the plugin.
    var version: Date? { folder.appending(path: ".claude-plugin/plugin.json").modified }

    static func validate(_ folder: URL) throws {
        guard FileManager.default.fileExists(atPath: folder.path) else {
            throw Refusal("The plugin's folder is gone: \(folder.tilde). If the plugin was updated, run its upgrade in your agent first. Then choose the folder in Settings, General.")
        }
        struct Manifest: Decodable { let name: String }
        let manifest = try? JSONDecoder().decode(Manifest.self, from: Data(contentsOf: folder.appending(path: ".claude-plugin/plugin.json")))
        guard manifest?.name == "agentlayer" else { throw Refusal("\(folder.path) isn't the agentlayer plugin.") }
    }

    /// The plugin a home's status line runs, read once, when the operator adds their first agent. The host already runs
    /// that path in every session of the home, so taking it here trusts nothing new. Only the plugin's own line counts: any
    /// other can name a folder the host never runs.
    static func used(by home: URL) -> URL? {
        struct Settings: Decodable {
            struct StatusLine: Decodable { let command: String }
            let statusLine: StatusLine
        }
        let file = home.appending(path: ".claude/settings.local.json")
        let settings = try? JSONDecoder().decode(Settings.self, from: Data(contentsOf: file))
        // The plugin writes no path a shell would read as another one.
        let own = #/bun (?:"--config=[^"$`\\]+" --no-env-file )?"(/[^"$`\\]+)/src/cli\.ts" statusline/#
        return settings?.statusLine.command.wholeMatch(of: own).map { URL(filePath: String($0.1)) }
    }

    /// Has the operator's shell run a line and end. With job control on (`+m` turns it off), an app started from a
    /// terminal would have its shell suspended for reaching for that terminal.
    static func askShell(_ line: String) -> [String] { ["+m", "-ilc", line] }

    /// Where Bun is, as the operator's own shell finds it: an app opened from Finder has no PATH of theirs.
    static func findBun() async throws -> String {
        let result = try await Subprocess.run("/bin/zsh", askShell("command -v bun"))
        guard let path = result.output.split(separator: "\n").last(where: { $0.hasPrefix("/") }) else {
            throw Refusal("Bun isn't installed, or your shell can't find it.")
        }
        return String(path)
    }
}
