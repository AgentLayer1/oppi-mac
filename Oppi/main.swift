import AppKit

#if DEBUG
    let screenshots: (any NSApplicationDelegate)? = Screenshots(CommandLine.arguments)
#else
    let screenshots: (any NSApplicationDelegate)? = nil
#endif

// The plugin runs this same executable to ask for something. That run shows nothing and answers with its exit code.
if screenshots == nil, let command = Command(CommandLine.arguments) {
    Task { exit(await command.run()) }
    dispatchMain()
}

let delegate = screenshots ?? AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
