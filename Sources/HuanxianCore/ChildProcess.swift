import Foundation

/// Runs a child process while draining both pipes, so a full 64KiB buffer cannot stall it.
public enum ChildProcess {
    public struct Output: Equatable {
        public var code: Int32
        public var stdout: Data
        public var stderr: Data
        public var timedOut: Bool

        public init(code: Int32, stdout: Data, stderr: Data, timedOut: Bool) {
            self.code = code
            self.stdout = stdout
            self.stderr = stderr
            self.timedOut = timedOut
        }

        public var stdoutText: String { String(data: stdout, encoding: .utf8) ?? "" }
        public var stderrText: String { String(data: stderr, encoding: .utf8) ?? "" }
    }

    public static func run(executable: String, arguments: [String], timeout: TimeInterval) -> Output {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let stdout = PipeBuffer()
        let stderr = PipeBuffer()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            stdout.append(out.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            stderr.append(err.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }
        do {
            try process.run()
        } catch {
            out.fileHandleForWriting.closeFile()
            err.fileHandleForWriting.closeFile()
            _ = group.wait(timeout: .now() + 1)
            return Output(code: 127, stdout: Data(), stderr: Data("\(error)\n".utf8), timedOut: false)
        }
        let limit = timeout > 0 ? timeout : 8
        let deadline = Date().addingTimeInterval(limit)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        let timedOut = process.isRunning
        if timedOut {
            process.terminate()
            let killBy = Date().addingTimeInterval(1)
            while process.isRunning && Date() < killBy {
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        process.waitUntilExit()
        _ = group.wait(timeout: .now() + 2)
        return Output(
            code: timedOut ? 124 : process.terminationStatus,
            stdout: stdout.data,
            stderr: stderr.data,
            timedOut: timedOut
        )
    }
}

private final class PipeBuffer {
    private let lock = NSLock()
    private var storage = Data()

    func append(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.lock()
        storage.append(data)
        lock.unlock()
    }

    var data: Data {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}
