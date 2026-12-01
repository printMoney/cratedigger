import Foundation

/// One Cratedigger per set of folders: two would overwrite each other's list of downloads.
/// Held until the process ends, however it ends.
public final class InstanceLock: @unchecked Sendable {
    private let descriptor: Int32

    /// nil: another process holds it. A folder that can't be written to never keeps the app
    /// from starting.
    public init?(file: URL) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        descriptor = open(file.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return }
        if flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            let isTaken = errno == EWOULDBLOCK
            if isTaken {
                close(descriptor)
                return nil
            }
            return
        }
        ftruncate(descriptor, 0)
        let pid = Data("\(getpid())\n".utf8)
        _ = pid.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
    }

    deinit {
        if descriptor >= 0 { close(descriptor) }
    }

    /// The process that holds it, as far as the file tells.
    public static func holder(of file: URL) -> pid_t? {
        (try? String(contentsOf: file, encoding: .utf8)).flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
}
