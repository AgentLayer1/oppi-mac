import Foundation

struct Rex: Workstation {
    static let bundleIdentifier = "com.superlogical.rex"
    /// Wherever the app is: some keep theirs in an Applications folder of their own.
    static var program: String {
        (Applications.location(of: bundleIdentifier) ?? URL(filePath: "/Applications/Rex.app")).appending(path: "Contents/Helpers/Rex Server.rex/Contents/MacOS/rex").path
    }

    var run: RunProgram = { try await Subprocess.run($0, $1) }
    var open: @Sendable (URL) async throws -> Void = { try await Applications.open($0) }
    var bringForward: @Sendable () async throws -> Void = { try await Applications.launch(bundleIdentifier) }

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

    // In the session named for the agent, the operator's own included, else in a new one of that name.
    private func addTab(_ launch: SessionLaunch) async throws -> String {
        let label = AgentLabel.read(for: launch.home)
        // `agent` is a function in the operator's shell profile, so it takes an interactive login shell to find it.
        let shell = ["-c", launch.home.folder.path, "--json", "--", "/bin/zsh", "-ilc", launch.command]
        let made = AgentLabel(name: label.title).argument
        let open = try await sessions()
        // With its emoji first, as Oppi names one or as a person might type it: the name alone could be a session about
        // something else.
        let names = [label.title, made, (label.emoji ?? "") + label.name, label.name]
        if let own = names.lazy.compactMap({ name in open.first { $0.isNamed(name) } }).first {
            _ = try await rex(["run", "-s", own.id, "--label", launch.title] + shell)
            return own.id
        }
        let created = try await rex(["new", made, "--window", launch.title] + shell)
        return try JSONDecoder().decode(Created.self, from: Data(created.output.utf8)).session
    }

    // A Rex that was closed takes a moment to answer once it opens, and until then its sessions look gone.
    private func sessions() async throws -> [Session] {
        for _ in 0 ..< 20 {
            if let answer = try? await rex(["ls", "--json"]) { return try Self.listed(in: answer) }
            try await Task.sleep(for: .milliseconds(250))
        }
        return try await Self.listed(in: rex(["ls", "--json"]))
    }

    private static func listed(in answer: ProcessResult) throws -> [Session] {
        struct Listing: Decodable { let sessions: [Session] }
        return try JSONDecoder().decode(Listing.self, from: Data(answer.output.utf8)).sessions
    }

    private struct Session: Decodable {
        let id: String
        let label: String?

        enum CodingKeys: String, CodingKey {
            case id = "session_id"
            case label
        }

        /// Whether a person would read its label as this name: letter case and extra spaces don't count, nor the mark
        /// nobody sees that an emoji can carry.
        func isNamed(_ name: String) -> Bool {
            func plain(_ text: String) -> String {
                String(String.UnicodeScalarView(text.unicodeScalars.filter { $0 != "\u{FE0F}" }))
                    .lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            }
            return label.map(plain) == plain(name)
        }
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
