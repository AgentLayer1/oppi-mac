import Foundation

/// Where the operator's sessions open.
protocol Workstation: Sendable {
    func check() async -> Access
    /// Opens it, and says how it went in a line for the operator.
    func openSession(_ launch: SessionLaunch) async throws -> String
}

enum Access: Equatable, Sendable {
    case ready
    case notInstalled
    case denied(howToFix: String)
    case failed(String)
}

/// A session to open, made only from checked parts.
struct SessionLaunch: Equatable, Sendable {
    static let promptFolder = URL.applicationSupportDirectory.appending(path: "Oppi/Prompts")
    private static let day: TimeInterval = 86400
    /// What the plugin may ask for, word for word, since it goes into the shell line as it is.
    private static let launchers = ["claude", "agent", "codex", "agent --codex"]
    /// The ones that can open a closed conversation again on a new message.
    private static let resumers = ["claude", "agent"]

    let home: AgentHome
    let title: String
    /// Whether it takes a message to a conversation that is waiting for one.
    let isResuming: Bool
    /// The shell line that starts it. The prompt waits in a file of the app's own: a file in the home could change between
    /// a check here and the shell reading it.
    let command: String

    init(home: AgentHome, prompt: String, launcher: String, title: String, resuming session: UUID? = nil, folder: URL = promptFolder) throws {
        guard Self.launchers.contains(launcher) else {
            throw Refusal("Oppi starts only Claude Code or Codex, not \(launcher).")
        }
        guard session == nil || Self.resumers.contains(launcher) else {
            throw Refusal("Oppi can't open a closed session again with \(launcher).")
        }
        guard !prompt.isEmpty else { throw Refusal("There's nothing to tell the session.") }
        self.home = home
        isResuming = session != nil
        self.title = AgentLabel(name: title).argument
        let start = session.map { "\(launcher) --resume \($0.uuidString.lowercased())" } ?? launcher
        command = try "\(start) -- \"$(cat \(Self.quoted(Self.keep(prompt, in: folder))))\""
    }

    /// One shell word, whatever is in it.
    static func quoted(_ word: String) -> String {
        "'\(word.replacing("'", with: "'\\''"))'"
    }

    // A session reads its prompt as it opens, so a day later the file has done its job.
    private static func keep(_ prompt: String, in folder: URL) throws -> String {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let cutoff = Date.now - day
        for old in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where old.pathExtension == "prompt" {
            if UUID(uuidString: old.deletingPathExtension().lastPathComponent) != nil, let modified = old.modified, modified < cutoff {
                unlink(old.path)
            }
        }
        let file = folder.appending(path: "\(UUID().uuidString).prompt")
        let descriptor = open(file.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else { throw Refusal("The prompt couldn't be saved in \(folder.path).") }
        try FileHandle(fileDescriptor: descriptor, closeOnDealloc: true).write(contentsOf: Data(prompt.utf8))
        return file.path
    }
}

/// A document in a home. Anything else a click names is refused, since opening it could run it.
struct HomeFile: Equatable, Sendable {
    static let documents: Set = ["html", "md", "txt", "pdf", "csv", "png", "jpg", "svg"]

    let url: URL

    init(home: AgentHome, path: String) throws {
        guard let folder = RealPath(home.folder.path), let file = RealPath(path), file.isInside(folder) else {
            throw Refusal("\(path) isn't in this agent's home.")
        }
        let url = URL(filePath: file.path)
        guard Self.documents.contains(url.pathExtension.lowercased()), try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw Refusal("\(url.lastPathComponent) isn't a document Oppi opens.")
        }
        self.url = url
    }
}
