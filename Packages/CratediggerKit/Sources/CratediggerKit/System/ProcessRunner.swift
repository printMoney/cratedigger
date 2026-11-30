import Foundation

/// Result of a short helper process (`--version`, `ditto`, `codesign`, `xattr`).
public struct ProcessResult: Sendable, Equatable {
    public var status: Int32
    /// Ended by a signal (e.g. SIGKILL when macOS rejects a code signature).
    public var killedBySignal: Bool
    /// The signal number when `killedBySignal`.
    public var signal: Int32?
    public var timedOut: Bool
    public var output: String
    public var errorOutput: String

    public var succeeded: Bool { status == 0 && !killedBySignal && !timedOut }
}

/// Runs a program with an argument array (never through a shell) and collects its
/// output. For short helpers only: download jobs stream their lines in the engine.
public enum ProcessRunner {
    public static func run(
        _ executable: URL,
        arguments: [String] = [],
        environment: [String: String]? = nil,
        timeout: Duration = .seconds(120)
    ) async throws -> ProcessResult {
        // Output goes to temporary files: no pipe can fill up and block the child.
        let scratch = FileManager.default.temporaryDirectory
            .appending(path: "cratedigger-process-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let outURL = scratch.appending(path: "out"), errURL = scratch.appending(path: "err")
        FileManager.default.createFile(atPath: outURL.path, contents: nil)
        FileManager.default.createFile(atPath: errURL.path, contents: nil)
        let out = try FileHandle(forWritingTo: outURL), err = try FileHandle(forWritingTo: errURL)
        defer {
            try? out.close()
            try? err.close()
        }

        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let environment { process.environment = environment }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = err

        let watchdog = Watchdog()
        let child = Child()
        // A cancelled task (the user typed on, or left) must not leave its program running.
        let ended: (Int32, Process.TerminationReason) = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = { finished in
                    child.ended()
                    continuation.resume(returning: (finished.terminationStatus, finished.terminationReason))
                }
                do {
                    try process.run()
                } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: error)
                    return
                }
                let pid = process.processIdentifier
                child.started(pid)
                // Cancelled as soon as the process ends; otherwise TERM, then KILL.
                watchdog.task = Task.detached {
                    do { try await Task.sleep(for: timeout) } catch { return }
                    TimeoutMarker.mark(scratch)
                    kill(pid, SIGTERM)
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    kill(pid, SIGKILL)
                }
            }
        } onCancel: {
            child.stop()
        }
        watchdog.task?.cancel()
        try Task.checkCancellation()
        let output = (try? String(contentsOf: outURL, encoding: .utf8)) ?? ""
        let errorOutput = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
        return ProcessResult(status: ended.0, killedBySignal: ended.1 == .uncaughtSignal,
                             signal: ended.1 == .uncaughtSignal ? ended.0 : nil, timedOut: TimeoutMarker.isMarked(scratch), output: output, errorOutput: errorOutput)
    }

    /// The running process, so cancelling can stop it: never after it ended (its number may
    /// belong to another program by then).
    final class Child: @unchecked Sendable {
        private let lock = NSLock()
        private var pid: pid_t?
        private var stopped = false

        func started(_ pid: pid_t) {
            lock.withLock {
                self.pid = pid
                if stopped { kill(pid, SIGKILL) }
            }
        }

        func ended() { lock.withLock { pid = nil } }

        func stop() {
            lock.withLock {
                stopped = true
                if let pid { kill(pid, SIGKILL) }
            }
        }
    }

    final class Watchdog: @unchecked Sendable {
        var task: Task<Void, Never>?
    }

    /// Records that a run hit its timeout (a file in the run's scratch folder, so no shared state).
    enum TimeoutMarker {
        static func mark(_ scratch: URL) {
            FileManager.default.createFile(atPath: scratch.appending(path: "timed-out").path, contents: nil)
        }

        static func isMarked(_ scratch: URL) -> Bool {
            FileManager.default.fileExists(atPath: scratch.appending(path: "timed-out").path)
        }
    }
}
