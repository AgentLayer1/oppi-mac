import AppKit

// The plugin runs this same executable to open a session or a file. That run shows nothing and answers with its exit code.
if let command = Command(CommandLine.arguments) {
    Task { exit(await command.run()) }
    dispatchMain()
}

#if DEBUG
    let delegate: any NSApplicationDelegate = Screenshots(CommandLine.arguments) ?? AppDelegate()
#else
    let delegate = AppDelegate()
#endif
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
