import AppKit
import SwiftTerm

/// One agent's heartbeat: the agent's own interactive session, or the plugin's runner for Codex, in a terminal nobody has
/// to look at.
@MainActor
final class HeartbeatSession: NSObject, @preconcurrency LocalProcessTerminalViewDelegate {
    let id: String
    let engine: HeartbeatSettings.Engine
    private(set) var isRunning = false
    let home: AgentHome
    private let terminal = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 860, height: 560))
    private let output: OutputGuard
    private let ended: () -> Void
    private var window: NSWindow?

    init(
        home: AgentHome, id: String, engine: HeartbeatSettings.Engine = .claude, command: String, environment: [String: String],
        ended: @escaping () -> Void
    ) {
        self.home = home
        self.id = id
        self.engine = engine
        self.ended = ended
        output = OutputGuard(terminal)
        super.init()
        terminal.processDelegate = self
        terminal.terminalDelegate = output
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
    static func command(everyMinutes: Int, launcher: String, id: String) -> String {
        "unset ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN; \(launcher) --session-id \(id) -- '/heartbeat \(everyMinutes)m'"
    }

    /// The plugin's own runner, which asks Codex for each job. A shell of the operator's starts it, since only theirs
    /// reliably finds `codex`.
    static func command(everyMinutes: Int, plugin: Plugin, id: String) -> String {
        let words = ["heartbeat", "run", "--engine=codex", "--every=\(everyMinutes)m", "--id=\(id)"]
        return ([plugin.bun] + plugin.arguments(words)).map(SessionLaunch.quoted).joined(separator: " ")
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

    /// Tells it its new interval. Codex's runner takes one only as it starts, so it ends, and the rule opens the next.
    func check(every minutes: Int) async {
        if engine == .codex { await end() } else { await say("/heartbeat \(minutes)m") }
    }

    /// Turns the heartbeat off the way the operator would, so its work is recorded and its lock let go, then ends the
    /// session. Whatever is left after 15 seconds is ended with it.
    func end() async {
        guard isRunning else { return }
        if engine == .codex {
            // Ctrl-C, which is how its runner is turned off.
            terminal.send(txt: "\u{03}")
        } else {
            // Closes any question it is showing, which the Return below would otherwise answer.
            terminal.send(txt: "\u{1B}")
            try? await Task.sleep(for: .milliseconds(300))
            await say("/heartbeat off")
        }
        await wait(upTo: 10) { [home, id] in HeartbeatRecord.read(home).lock?.isHeld(by: id) != true }
        if engine != .codex { await say("/exit") }
        await wait(upTo: 5) { [weak self] in self?.isRunning != true }
        if isRunning { await stop() }
        window?.close()
    }

    // The shell ignores a plain request to end, and passes a hang-up on to what it runs.
    private func stop() async {
        let shell = terminal.process.shellPid
        terminal.terminate()
        kill(shell, SIGHUP)
        await wait(upTo: 2) { !isRunning }
        guard isRunning else { return }
        kill(shell, SIGKILL)
        finish()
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

/// Stands between what a session prints and the Mac. A program can print links and clipboard writes, so here only a web
/// link opens, on a click, and nothing reaches the clipboard but what the operator copies.
@MainActor
private final class OutputGuard: @preconcurrency TerminalViewDelegate {
    private unowned let terminal: LocalProcessTerminalView

    init(_ terminal: LocalProcessTerminalView) {
        self.terminal = terminal
    }

    func requestOpenLink(source _: TerminalView, link: String, params _: [String: String]) {
        if let url = URL(string: link), url.isWeb { NSWorkspace.shared.open(url) }
    }

    func clipboardCopy(source _: TerminalView, content _: Data) {}
    func bell(source _: TerminalView) {}
    func iTermContent(source _: TerminalView, content _: ArraySlice<UInt8>) {}

    func send(source: TerminalView, data: ArraySlice<UInt8>) { terminal.send(source: source, data: data) }
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) { terminal.sizeChanged(source: source, newCols: newCols, newRows: newRows) }
    func setTerminalTitle(source: TerminalView, title: String) { terminal.setTerminalTitle(source: source, title: title) }
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) { terminal.hostCurrentDirectoryUpdate(source: source, directory: directory) }
    func scrolled(source: TerminalView, position: Double) { terminal.scrolled(source: source, position: position) }
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) { terminal.rangeChanged(source: source, startY: startY, endY: endY) }
}
