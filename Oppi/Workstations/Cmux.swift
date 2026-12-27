import Foundation

struct Cmux: Workstation {
    static let bundleIdentifier = "com.cmuxterm.app"
    /// Wherever the app is: some keep theirs in an Applications folder of their own.
    static var program: String {
        (Applications.location(of: bundleIdentifier) ?? URL(filePath: "/Applications/cmux.app")).appending(path: "Contents/Resources/bin/cmux").path
    }

    var run: RunProgram = { try await Subprocess.run($0, $1) }
    var bringForward: @Sendable () async throws -> Void = { try await Applications.launch(bundleIdentifier) }

    func check() async -> Access {
        guard FileManager.default.isExecutableFile(atPath: Self.program) else { return .notInstalled }
        do {
            _ = try await cmux(["--json", "tree", "--all"])
            return .ready
        } catch let refusal as Refusal where refusal.errorDescription?.contains("Access denied") == true {
            return .denied(
                howToFix: "cmux only takes commands from programs it started. In cmux, open Settings → Automation, set Socket Control Mode to Password and choose a password."
            )
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    func openSession(_ launch: SessionLaunch) async throws -> String {
        try await bringForward()
        let workspace = try await workspace(for: launch.home)
        // Selecting first brings the new tab into view; a failed select still opens it.
        _ = try? await cmux(["select-workspace", "--workspace", workspace])
        _ = try await cmux(["new-surface", "--workspace", workspace, "--working-directory", launch.home.folder.path, "--focus", "true", "--command", launch.command])
        return "Opened in cmux."
    }

    private func workspace(for home: AgentHome) async throws -> String {
        let tree = try await tree()
        let inWindow = tree.active?.windowRef.map { ["--window", $0] } ?? []
        let listed: Workspaces = try await answer(["--json", "workspace", "list"] + inWindow)
        if let found = listed.workspace(at: home.folder) {
            return found
        }
        let name = AgentLabel.read(for: home).argument
        let made: Created = try await answer(["--json", "workspace", "create", "--cwd", home.folder.path, "--name", name] + inWindow)
        return made.workspaceId
    }

    // A cmux that was closed takes a moment to answer once it opens.
    private func tree() async throws -> Tree {
        for _ in 0 ..< 20 {
            do {
                return try await answer(["--json", "tree", "--all"])
            } catch let refusal as Refusal where refusal.errorDescription?.contains("Access denied") != true {
                try await Task.sleep(for: .milliseconds(250))
            }
        }
        return try await answer(["--json", "tree", "--all"])
    }

    private func answer<Reply: Decodable>(_ arguments: [String]) async throws -> Reply {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Reply.self, from: Data(try await cmux(arguments).output.utf8))
    }

    private func cmux(_ arguments: [String]) async throws -> ProcessResult {
        let result = try await run(Self.program, arguments)
        guard result.isSuccess else { throw Refusal(result.message.isEmpty ? "cmux didn't answer." : result.message) }
        return result
    }
}

extension Cmux {
    struct Tree: Decodable {
        struct Active: Decodable { let windowRef: String? }
        let active: Active?
    }

    struct Created: Decodable { let workspaceId: String }

    struct Workspaces: Decodable {
        struct Workspace: Decodable {
            let id: String
            let selected: Bool?
            let currentDirectory: String?
        }

        let workspaces: [Workspace]

        /// The workspace whose folder is exactly this one, the selected one first.
        func workspace(at folder: URL) -> String? {
            let mine = workspaces.filter { $0.currentDirectory.map { URL(filePath: $0).standardizedFileURL.path } == folder.standardizedFileURL.path }
            return (mine.first { $0.selected == true } ?? mine.first)?.id
        }
    }
}
