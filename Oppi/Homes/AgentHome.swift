import Foundation

/// A folder an agent lives in, as the operator added it.
struct AgentHome: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let folder: URL
    /// Optional so a list saved before this existed still reads.
    var heartbeat: HeartbeatSettings?
    /// What the operator ticked for this agent. Optional for the same reason.
    var calendars: [CalendarChoice]?

    /// The page's own address, which its links are read against. What loads there comes from the plugin, not this file.
    var page: URL { folder.appending(path: "dashboard.sidebar.html") }
    var feed: URL { folder.appending(path: ".state/cache/sidebar/data.json") }
    var heartbeatView: URL { folder.appending(path: ".state/cache/heartbeat.json") }
    var runnerLock: URL { folder.appending(path: ".state/live/heartbeat/runner.json") }
    var calendarFile: URL { folder.appending(path: ".state/cache/calendar.json") }
}

/// The agent's name and emoji, as its sidebar data gives them.
struct AgentLabel: Decodable, Equatable, Sendable {
    let name: String
    let emoji: String?

    init(name: String, emoji: String? = nil) {
        self.name = name
        self.emoji = emoji
    }

    static func read(for home: AgentHome) -> AgentLabel {
        let read = try? JSONDecoder().decode(AgentLabel.self, from: Data(contentsOf: home.feed))
        return read ?? AgentLabel(name: home.folder.lastPathComponent)
    }

    /// The emoji and name, as a tab or a row shows them.
    var title: String { emoji.map { "\($0) \(name)" } ?? name }

    /// The name as a program's argument. The agent can write it, so it never starts like an option.
    var argument: String {
        let plain = name.components(separatedBy: .controlCharacters).joined().drop { $0 == "-" || $0.isWhitespace }
        return plain.isEmpty ? "Agent" : String(plain.prefix(40))
    }
}
