import Foundation

/// Where an existing path leads, every link followed.
struct RealPath: Equatable, Sendable {
    let path: String

    init?(_ path: String) {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        self.path = String(cString: resolved)
    }

    func isInside(_ folder: RealPath) -> Bool {
        path.hasPrefix(folder.path + "/")
    }
}

/// Why the app won't act on what it was handed.
struct Refusal: LocalizedError, Equatable {
    let errorDescription: String?

    init(_ reason: String) {
        errorDescription = reason
    }
}
