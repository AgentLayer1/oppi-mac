import Foundation
import Synchronization

struct ProcessResult: Equatable, Sendable {
    let status: Int32
    let output: String
    let errors: String

    var isSuccess: Bool { status == 0 }
    /// What the program said about itself, for a message to the operator.
    var message: String {
        let said = errors.isEmpty ? output : errors
        return said.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Runs a program and waits for it. A test hands in its own.
typealias RunProgram = @Sendable (_ program: String, _ arguments: [String]) async throws -> ProcessResult

enum Subprocess {
    /// What a program gets unless it is given its own: the app's environment, always with the home folder. An app can be
    /// opened without one, and a program then looks for its files in /Library instead of the operator's.
    static func inherited(_ own: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        own.merging(["HOME": home]) { mine, real in ["", "/"].contains(mine) ? real : mine }
    }

    /// The operator's home folder as the account names it, whatever the environment says.
    static let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()

    /// Runs a program to its end, or stops it at the timeout or when the task is cancelled.
    static func run(
        _ program: String,
        _ arguments: [String],
        environment: [String: String]? = nil,
        directory: URL? = nil,
        timeout: Duration = .seconds(30)
    ) async throws -> ProcessResult {
        let process = Process()
        process.executableURL = URL(filePath: program)
        process.arguments = arguments
        process.environment = environment ?? inherited()
        process.currentDirectoryURL = directory
        process.standardInput = FileHandle.nullDevice
        let (output, errors) = (try Capture(), try Capture())
        process.standardOutput = output.handle
        process.standardError = errors.handle

        let isLate = Mutex(false)
        let status = try await withTaskCancellationHandler {
            let deadline = Task {
                try await Task.sleep(for: timeout)
                isLate.withLock { $0 = true }
                process.stop()
            }
            defer { deadline.cancel() }
            return try await withCheckedThrowingContinuation { ended in
                process.terminationHandler = { ended.resume(returning: $0.terminationStatus) }
                do {
                    try process.run()
                } catch {
                    process.terminationHandler = nil
                    ended.resume(throwing: error)
                }
                if Task.isCancelled { process.stop() }
            }
        } onCancel: {
            process.stop()
        }
        try Task.checkCancellation()
        guard !isLate.withLock({ $0 }) else {
            throw Refusal("\(process.executableURL?.lastPathComponent ?? program) didn't answer in time.")
        }
        return ProcessResult(status: status, output: output.text, errors: errors.text)
    }
}

private extension Process {
    func stop() {
        guard isRunning else { return }
        terminate()
        let pid = processIdentifier
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [weak self] in
            if self?.isRunning == true { kill(pid, SIGKILL) }
        }
    }
}

/// What a program prints, in a file with no name. A pipe would keep the reader waiting on anything the program left
/// running behind it, such as a job in the operator's shell profile.
private final class Capture: @unchecked Sendable {
    private let file: UnsafeMutablePointer<FILE>
    let handle: FileHandle

    init() throws {
        guard let file = tmpfile() else { throw CocoaError(.fileWriteUnknown) }
        self.file = file
        handle = FileHandle(fileDescriptor: fileno(file), closeOnDealloc: false)
    }

    deinit { fclose(file) }

    var text: String {
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 65536)
        while case let count = pread(handle.fileDescriptor, &chunk, chunk.count, off_t(data.count)), count > 0 {
            data.append(contentsOf: chunk[..<count])
        }
        return String(decoding: data, as: UTF8.self)
    }
}
