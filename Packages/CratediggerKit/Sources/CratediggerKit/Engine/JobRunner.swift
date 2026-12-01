import Foundation

/// Handle to a running yt-dlp process: pause and cancel send SIGINT (SPEC §5),
/// so partial files stay and yt-dlp can resume them later.
public final class ProcessHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var pid: pid_t = 0
    private var finished = false
    private var interruptedFlag = false
    private var killedFlag = false

    public init() {}

    func started(_ pid: pid_t) {
        lock.withLock {
            self.pid = pid
            // Paused or cancelled in the moment before the process existed.
            if finished { return }
            if killedFlag { Darwin.kill(pid, SIGKILL) } else if interruptedFlag { Darwin.kill(pid, SIGINT) }
        }
    }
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
            killedFlag = true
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
        // Test homes keep yt-dlp's cache to themselves too (it would be ~/.cache/yt-dlp).
        if let home = base["CRATEDIGGER_HOME"], !home.isEmpty { environment["XDG_CACHE_HOME"] = AppPaths.standard(environment: base).caches.path }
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
            handle.ended() // before anything else: its pid may be reused from now on
            exitBox.set(ProcessExit(status: finished.terminationStatus, signaled: finished.terminationReason == .uncaughtSignal))
        }
        try process.run()
        handle.started(process.processIdentifier)
        if handle.wasInterrupted { handle.interrupt() } // paused before it even started

        let reader = LineReader(pipe.fileHandleForReading, onLine: onLine)
        let exit = await exitBox.value()
        // Drain what is left. A leftover child process may hold the pipe open, so the
        // end of output is awaited for at most 2 s after yt-dlp itself has exited.
        await reader.finish(within: .seconds(2))
        return exit
    }

    /// Reads a pipe through its own readability handler and calls `onLine` once per
    /// line, in order. (`FileHandle.bytes` was tried first: a quiet pipe held up the
    /// readers of every other running job, see DownloadEngineTests.)
    final class LineReader: @unchecked Sendable {
        private let lock = NSLock()
        private let handle: FileHandle
        private let onLine: @Sendable (String) -> Void
        private var buffer = Data()
        private var ended = false
        private var waiter: CheckedContinuation<Void, Never>?

        init(_ handle: FileHandle, onLine: @escaping @Sendable (String) -> Void) {
            self.handle = handle
            self.onLine = onLine
            handle.readabilityHandler = { [weak self] readable in
                self?.receive(readable.availableData)
            }
        }

        private func receive(_ data: Data) {
            if data.isEmpty {
                stop() // end of output
                return
            }
            lock.withLock {
                guard !ended else { return }
                buffer.append(data)
                emitCompleteLines()
            }
        }

        /// Called with the lock held, so lines leave in order.
        private func emitCompleteLines() {
            while let index = buffer.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
                let line = buffer[buffer.startIndex..<index]
                buffer.removeSubrange(buffer.startIndex...index)
                if !line.isEmpty { onLine(String(decoding: line, as: UTF8.self)) }
            }
        }

        /// Waits for the end of output, or `grace`, whichever comes first.
        func finish(within grace: Duration) async {
            let timer = Task {
                try? await Task.sleep(for: grace)
                self.stop()
            }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let done = lock.withLock { () -> Bool in
                    if ended { return true }
                    waiter = continuation
                    return false
                }
                if done { continuation.resume() }
            }
            timer.cancel()
        }

        private func stop() {
            let waiting = lock.withLock { () -> CheckedContinuation<Void, Never>? in
                guard !ended else { return nil }
                ended = true
                emitCompleteLines()
                if !buffer.isEmpty {
                    onLine(String(decoding: buffer, as: UTF8.self))
                    buffer.removeAll()
                }
                defer { waiter = nil }
                return waiter
            }
            // Not closed here: the handler may still be reading on its own queue. The pipe
            // closes when it is released.
            handle.readabilityHandler = nil
            waiting?.resume()
        }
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
