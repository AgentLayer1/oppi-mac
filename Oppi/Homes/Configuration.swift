import Foundation

enum WorkstationName: String, Codable, CaseIterable, Sendable {
    case cmux, rex, clipboard
}

/// What the operator chose. It lives in the app's own preferences, out of every agent's reach, and the `Oppi` command
/// reads the same ones.
struct Configuration: Codable, Equatable, Sendable {
    var homes: [AgentHome] = []
    /// The one folder whose code the app runs: the first agent's plugin, until the operator picks another.
    var pluginFolder: URL?
    var workstation = WorkstationName.cmux
    /// Whether notifications are off. Optional so preferences saved before this existed still read.
    var isQuiet: Bool?

    private static let key = "configuration"

    static func load(from defaults: UserDefaults = .standard) -> Configuration {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Configuration.self, from: $0) } ?? Configuration()
    }

    func save(to defaults: UserDefaults = .standard) {
        // Plain values, which always encode.
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    /// The home the operator added at `path`, whichever way it is spelled.
    func home(at path: String) -> AgentHome? {
        guard let real = RealPath(path) else { return nil }
        return homes.first { RealPath($0.folder.path) == real }
    }
}
