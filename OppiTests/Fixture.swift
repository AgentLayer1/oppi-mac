import Foundation
@testable import Oppi

/// A throwaway agent's home, with a folder beside it standing in for the rest of the Mac.
struct Fixture {
    let root: URL
    let home: AgentHome
    var outside: URL { root.appending(path: "outside") }
    var prompts: URL { root.appending(path: "prompts") }

    init() throws {
        let scratch = ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory()
        root = URL(filePath: scratch).appending(path: "oppi-\(UUID().uuidString)")
        home = AgentHome(id: UUID(), folder: root.appending(path: "Ada's home"))
        for folder in [home.folder.appending(path: "reports"), outside] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    func launch(_ prompt: String = "Plan it", launcher: String = "claude", title: String = "Plan") throws -> SessionLaunch {
        try SessionLaunch(home: home, prompt: prompt, launcher: launcher, title: title, folder: prompts)
    }

    @discardableResult
    func write(_ path: String, _ text: String = "text") throws -> String {
        let url = home.folder.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url.path
    }

    func link(_ path: String, to target: URL) throws -> String {
        let url = home.folder.appending(path: path)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)
        return url.path
    }
}

/// Every call a workstation made, answered from a script.
actor Calls {
    private(set) var made: [[String]] = []
    private let answer: @Sendable ([String]) -> ProcessResult

    init(_ answer: @escaping @Sendable ([String]) -> ProcessResult) {
        self.answer = answer
    }

    func take(_ arguments: [String]) -> ProcessResult {
        made.append(arguments)
        return answer(arguments)
    }
}

extension ProcessResult {
    static func said(_ output: String) -> ProcessResult { ProcessResult(status: 0, output: output, errors: "") }
    static func refused(_ why: String) -> ProcessResult { ProcessResult(status: 1, output: "", errors: why) }
}
