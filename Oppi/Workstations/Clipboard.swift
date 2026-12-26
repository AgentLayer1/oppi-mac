import AppKit

/// No workstation: a session's command goes on the clipboard, for whichever terminal the operator uses.
struct Clipboard: Workstation {
    var copy: @Sendable (String) -> Void = {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString($0, forType: .string)
    }

    func check() async -> Access { .ready }

    func openSession(_ launch: SessionLaunch) async throws -> String {
        copy("( cd \(SessionLaunch.quoted(launch.home.folder.path)) && \(launch.command) )")
        return "Its command is copied: paste it in a terminal."
    }
}
