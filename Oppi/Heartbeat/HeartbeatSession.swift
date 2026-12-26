import AppKit
import SwiftTerm

/// One agent's heartbeat: the agent's own interactive session, in a terminal nobody has to look at.
@MainActor
final class HeartbeatSession: NSObject, @preconcurrency LocalProcessTerminalViewDelegate {
    let id: String
    private(set) var isRunning = false
    private let home: AgentHome
    private let terminal = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 860, height: 560))
    private let ended: () -> Void
    private var window: NSWindow?

    init(home: AgentHome, id: String, command: String, environment: [String: String], ended: @escaping () -> Void) {
        self.home = home
        self.id = id
        self.ended = ended
        super.init()
        terminal.processDelegate = self
        terminal.startProcess(
            executable: "/bin/zsh",
            args: ["-ilc", command],
            environment: environment.merging(["TERM": "xterm-256color", "COLORTERM": "truecolor"]) { $1 }.map { "\($0)=\($1)" },
            currentDirectory: home.folder.path
        )
        isRunning = terminal.process.running
    }

    /// Signed in the way the operator's own sessions are, on their subscription: a key left in a shell profile would
    /// bill the API instead, so it is dropped first.
    static func command(_ settings: HeartbeatSettings, launcher: String, id: String) -> String {
        switch settings.engine {
        case .claude:
            "unset ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN; \(launcher) --session-id \(id) -- '/heartbeat \(settings.everyMinutes)m'"
        }
    }

    /// Shows the session as it is. Closing the window leaves it running.
    func show(title: String) {
        if window == nil {
            let shown = NSWindow(contentRect: terminal.frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            shown.isReleasedWhenClosed = false
            shown.contentView = terminal
            shown.center()
            window = shown
        }
        window?.title = "\(title)'s heartbeat"
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// Turns the heartbeat off the way the operator would, so its work is recorded and its lock let go, then ends the
    /// session. Whatever is left after 15 seconds is ended with it.
    func end() async {
        guard isRunning else { return }
        await say("/heartbeat off")
        await wait(upTo: 10) { [home, id] in HeartbeatRecord.read(home).lock?.isHeld(by: id) != true }
        await say("/exit")
        await wait(upTo: 5) { [weak self] in self?.isRunning != true }
        if isRunning { stop() }
        window?.close()
    }

    // The shell ignores a plain request to end, and passes a hang-up on to what it runs.
    private func stop() {
        let shell = terminal.process.shellPid
        terminal.terminate()
        kill(shell, SIGHUP)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, isRunning else { return }
            kill(shell, SIGKILL)
            finish()
        }
    }

    // The line is cleared first, in case someone left words there, and Return comes on its own: sent together, the
    // session takes it as part of a paste.
    private func say(_ line: String) async {
        guard isRunning else { return }
        terminal.send(txt: "\u{15}\(line)")
        try? await Task.sleep(for: .milliseconds(300))
        terminal.send(txt: "\r")
    }

    private func wait(upTo seconds: Int, until done: () -> Bool) async {
        for _ in 0 ..< seconds * 5 where !done() {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    private func finish() {
        guard isRunning else { return }
        isRunning = false
        ended()
    }

    func processTerminated(source _: TerminalView, exitCode _: Int32?) { finish() }

    func sizeChanged(source _: LocalProcessTerminalView, newCols _: Int, newRows _: Int) {}
    func setTerminalTitle(source _: LocalProcessTerminalView, title _: String) {}
    func hostCurrentDirectoryUpdate(source _: TerminalView, directory _: String?) {}
}
