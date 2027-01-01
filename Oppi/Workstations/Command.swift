import Foundation

/// What the plugin asks of the app by running its executable: it does the work, says why when it can't, and exits.
enum Command: Equatable {
    /// The prompt arrives on standard input.
    case openSession(home: String, launcher: String, title: String)
    /// Opens a closed session again. What to say next in it arrives on standard input.
    case resumeSession(home: String, launcher: String, title: String, session: String)
    case openFile(home: String, path: String)
    /// The words arrive on standard input.
    case notify(home: String, title: String)
    /// From a newer plugin. Taken for someone opening the app, it would replace the one that is running.
    case unknown(String)

    /// Nil when the app was simply opened.
    init?(_ arguments: [String]) {
        let words = Array(arguments.dropFirst())
        func value(_ flag: String) -> String {
            words.firstIndex(of: flag).flatMap { words.indices.contains($0 + 1) ? words[$0 + 1] : nil } ?? ""
        }
        switch words.first {
        case "open-session":
            self = .openSession(home: value("--home"), launcher: value("--launcher"), title: value("--title"))
        case "resume-session":
            self = .resumeSession(home: value("--home"), launcher: value("--launcher"), title: value("--title"), session: value("--session"))
        case "open-file":
            self = .openFile(home: value("--home"), path: value("--path"))
        case "notify":
            self = .notify(home: value("--home"), title: value("--title"))
        case let word? where !word.hasPrefix("-"):
            self = .unknown(word)
        default:
            return nil
        }
    }

    /// Less than the plugin waits, so what happened here is what it hears.
    private static let timeout = Duration.seconds(15)

    func run(
        _ configuration: Configuration = .load(),
        prompt: @Sendable () throws -> String = { String(decoding: try FileHandle.standardInput.readToEnd() ?? Data(), as: UTF8.self) },
        openDocument: @escaping @Sendable (URL) async throws -> Void = { try await Applications.openDocument($0) },
        show: @escaping @Sendable (Notice) async throws -> Void = { try await $0.show() }
    ) async -> Int32 {
        do {
            switch self {
            case let .openSession(home, launcher, title):
                try await open(SessionLaunch(home: added(home, in: configuration), prompt: prompt(), launcher: launcher, title: title), in: configuration)
            case let .resumeSession(home, launcher, title, session):
                guard let session = UUID(uuidString: session) else { throw Refusal("That isn't a session Oppi can open again.") }
                try await open(SessionLaunch(home: added(home, in: configuration), prompt: prompt(), launcher: launcher, title: title, resuming: session), in: configuration)
            case let .openFile(home, path):
                try await openDocument(HomeFile(home: added(home, in: configuration), path: path).url)
            case let .notify(home, title):
                // Taken without a word when they're off, whatever it says, since a refusal makes the plugin show its own.
                if configuration.isQuiet != true {
                    try await show(Notice(home: added(home, in: configuration), title: title, body: prompt()))
                }
            case let .unknown(word):
                throw Refusal("This Oppi doesn't know \(word). Update the app.")
            }
            return 0
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            return 1
        }
    }

    private func open(_ launch: SessionLaunch, in configuration: Configuration) async throws {
        let workstation = configuration.workstation.workstation
        print(try await Self.withinTimeout { try await workstation.openSession(launch) })
    }

    private static func withinTimeout(_ work: @escaping @Sendable () async throws -> String) async throws -> String {
        try await withThrowingTaskGroup { group in
            group.addTask(operation: work)
            group.addTask {
                try await Task.sleep(for: timeout)
                throw Refusal("It took too long. Check whether the session opened before trying again.")
            }
            defer { group.cancelAll() }
            return try await group.next() ?? ""
        }
    }

    private func added(_ path: String, in configuration: Configuration) throws -> AgentHome {
        guard let home = configuration.home(at: path) else { throw Refusal("\(path) isn't one of the homes in Oppi's settings.") }
        return home
    }
}
