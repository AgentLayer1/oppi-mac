import Foundation

struct Rex: Workstation {
    static let bundleIdentifier = "com.superlogical.rex"
    static let program = "/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex"

    var run: RunProgram = { try await Subprocess.run($0, $1) }
    var open: @Sendable (URL) async throws -> Void = { try await Applications.open($0) }
    var bringForward: @Sendable () async throws -> Void = { try await Applications.launch(bundleIdentifier) }
    var sessions = RexSessions()

    func check() async -> Access {
        guard FileManager.default.isExecutableFile(atPath: Self.program) else { return .notInstalled }
        do {
            _ = try await rex(["ls", "--json"])
            return .ready
        } catch {
            let why = error.localizedDescription
            return .failed(why.contains("no Rex server is running") ? "Rex isn't open. Open it, then check again." : why)
        }
    }

    func openSession(_ launch: SessionLaunch) async throws -> String {
        try await bringForward()
        let session = try await addTab(launch)
        guard let link = URL(string: "rex://session/\(session)") else { throw Refusal("Rex named a session Oppi can't read: \(session)") }
        try await open(link)
        return "Opened in Rex."
    }

    // The home's own session when it is still there, else a new one, remembered by home: two agents can share a name.
    private func addTab(_ launch: SessionLaunch) async throws -> String {
        // `agent` is a function in the operator's shell profile, so it takes an interactive login shell to find it.
        let shell = ["-c", launch.home.folder.path, "--json", "--", "/bin/zsh", "-ilc", launch.command]
        if let known = sessions[launch.home], (try? await rex(["session", "inspect", known, "--json"])) != nil {
            _ = try await rex(["run", "-s", known, "--label", launch.title] + shell)
            return known
        }
        let made = try await rex(["new", AgentLabel.read(for: launch.home).argument, "--window", launch.title] + shell)
        let session = try JSONDecoder().decode(Created.self, from: Data(made.output.utf8)).session
        sessions[launch.home] = session
        return session
    }

    private struct Created: Decodable {
        let session: String
        enum CodingKeys: String, CodingKey { case session = "session_id" }
    }

    // Never `autostart`: a server the app started would belong to it, and to its permissions.
    private func rex(_ arguments: [String]) async throws -> ProcessResult {
        let result = try await run(Self.program, ["--autostart=false"] + arguments)
        guard result.isSuccess else { throw Refusal(result.message.isEmpty ? "Rex didn't answer." : result.message) }
        return result
    }
}

/// Which Rex session is each home's. `UserDefaults` is documented as thread-safe but not marked `Sendable`.
struct RexSessions: @unchecked Sendable {
    var defaults = UserDefaults.standard

    subscript(home: AgentHome) -> String? {
        get { defaults.string(forKey: "rex.\(home.id)") }
        nonmutating set { defaults.set(newValue, forKey: "rex.\(home.id)") }
    }
}
