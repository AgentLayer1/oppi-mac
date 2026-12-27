import AppKit
import UniformTypeIdentifiers

/// The other apps on this Mac.
enum Applications {
    static func location(of bundleIdentifier: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
    }

    /// Opens the app, or brings it to the front.
    static func launch(_ bundleIdentifier: String) async throws {
        guard let app = location(of: bundleIdentifier) else {
            throw Refusal("The terminal chosen in Oppi isn't installed. Choose another in Settings, Workstation.")
        }
        _ = try await NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }

    /// Opens a document in the operator's app for its type, never the one the file names for itself: an agent can mark a
    /// file of its own to open in Terminal, which would run it.
    static func openDocument(_ file: URL) async throws {
        let workspace = NSWorkspace.shared
        guard let app = UTType(filenameExtension: file.pathExtension).flatMap({ workspace.urlForApplication(toOpen: $0) })
            ?? workspace.urlForApplication(toOpen: .plainText)
        else {
            throw Refusal("No app on this Mac opens \(file.lastPathComponent).")
        }
        _ = try await workspace.open([file], withApplicationAt: app, configuration: .init())
    }

    static func open(_ url: URL) async throws {
        _ = try await NSWorkspace.shared.open(url, configuration: .init())
    }
}

extension WorkstationName {
    var workstation: any Workstation {
        switch self {
        case .rex: Rex()
        case .cmux: Cmux()
        case .clipboard: Clipboard()
        }
    }

    var title: String {
        switch self {
        case .rex: "Rex"
        case .cmux: "cmux"
        case .clipboard: "None"
        }
    }

    var download: URL? {
        switch self {
        case .rex: URL(string: "https://superlogical.com/rex/download")
        case .cmux: URL(string: "https://cmux.com")
        case .clipboard: nil
        }
    }
}
