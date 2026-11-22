import Foundation

/// Handle to a running yt-dlp process: pause and cancel send SIGINT (SPEC §5),
/// so partial files stay and yt-dlp can resume them later.
public final class ProcessHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var pid: pid_t = 0
    private var finished = false
    private var interruptedFlag = false

    public init() {}

    func started(_ pid: pid_t) { lock.withLock { self.pid = pid } }
    func ended() { lock.withLock { finished = true } }

    /// True once `interrupt()` was called.
    public var wasInterrupted: Bool { lock.withLock { interruptedFlag } }

    /// SIGINT: yt-dlp stops cleanly and keeps `.part` files.
    public func interrupt() {
        lock.withLock {
            interruptedFlag = true
            guard pid > 0, !finished else { return }
            Darwin.kill(pid, SIGINT)
        }
    }

    /// Last resort if yt-dlp ignores SIGINT.
    public func forceStop() {
        lock.withLock {
            guard pid > 0, !finished else { return }
            Darwin.kill(pid, SIGKILL)
        }
    }
}

public struct ProcessExit: Sendable, Equatable {
    public var status: Int32
    public var signaled: Bool

    /// yt-dlp's exit code when `--max-downloads` was reached: a success.
    public static let maxDownloadsReached: Int32 = 101

    public var succeeded: Bool { !signaled && (status == 0 || status == Self.maxDownloadsReached) }
}

/// Spawns yt-dlp with an argument array (never a shell) and streams every line of
/// stdout and stderr as it arrives (SPEC §11).
public enum JobRunner {
    /// PATH with the tool folders first, so yt-dlp finds ffmpeg/ffprobe/deno (SPEC §11).
    public static func environment(for tools: ToolPaths, base: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var environment = base
        let folders = [tools.ffmpeg, tools.deno, tools.ytDlp].map { URL(filePath: $0).deletingLastPathComponent().path }
        var seen = Set<String>()
        let first = folders.filter { seen.insert($0).inserted }
        environment["PATH"] = (first + [base["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"]).joined(separator: ":")
        // Predictable output: no colour codes, UTF-8 in and out.
        environment["PYTHONIOENCODING"] = "utf-8"
        environment["NO_COLOR"] = "1"
        return environment
    }

    /// Runs until the process ends and its output is drained. `onLine` is called in
    /// order, from a background task.
    public static func run(
        executable: URL,
        arguments: [String],
        environment: [String: String],
        handle: ProcessHandle = ProcessHandle(),
        onLine: @escaping @Sendable (String) -> Void
    ) async throws -> ProcessExit {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        // One pipe for both: yt-dlp flushes every line, so lines arrive in the order
        // they happened (ITEM, PP, DONE, errors), which two separate pipes can't keep.
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        let exitBox = ExitBox()
        process.terminationHandler = { finished in
            exitBox.set(ProcessExit(status: finished.terminationStatus, signaled: finished.terminationReason == .uncaughtSignal))
        }
        try process.run()
        handle.started(process.processIdentifier)
        if handle.wasInterrupted { handle.interrupt() } // paused before it even started

        await readLines(pipe.fileHandleForReading, onLine)
        let exit = await exitBox.value()
        handle.ended()
        return exit
    }

    static func readLines(_ handle: FileHandle, _ onLine: @Sendable (String) -> Void) async {
        do {
            for try await line in handle.bytes.lines { onLine(line) }
        } catch {
            // A read error ends the stream; the exit status tells what happened.
        }
        try? handle.close()
    }

    /// Delivers the exit status once, whether it arrives before or after anyone waits.
    final class ExitBox: @unchecked Sendable {
        private let lock = NSLock()
        private var exit: ProcessExit?
        private var waiter: CheckedContinuation<ProcessExit, Never>?

        func set(_ value: ProcessExit) {
            let waiter = lock.withLock { () -> CheckedContinuation<ProcessExit, Never>? in
                exit = value
                defer { self.waiter = nil }
                return self.waiter
            }
            waiter?.resume(returning: value)
        }

        func value() async -> ProcessExit {
            await withCheckedContinuation { continuation in
                let ready = lock.withLock { () -> ProcessExit? in
                    if let exit { return exit }
                    waiter = continuation
                    return nil
                }
                if let ready { continuation.resume(returning: ready) }
            }
        }
    }
}
