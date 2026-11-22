import Foundation

/// The last lines of a job's output (SPEC §11: 500 per job), for the log view and "Copy log".
public struct JobLog: Sendable, Equatable {
    public static let defaultCapacity = 500

    public let capacity: Int
    private var storage: [String] = []
    /// Index of the oldest line once the buffer is full.
    private var head = 0
    /// Lines that no longer fit.
    public private(set) var droppedCount = 0

    public init(capacity: Int = JobLog.defaultCapacity) {
        self.capacity = max(1, capacity)
        storage.reserveCapacity(min(self.capacity, 64))
    }

    public mutating func append(_ line: String) {
        if storage.count < capacity {
            storage.append(line)
        } else {
            storage[head] = line
            head = (head + 1) % capacity
            droppedCount += 1
        }
    }

    public mutating func append(contentsOf lines: some Sequence<String>) {
        for line in lines { append(line) }
    }

    /// Oldest first.
    public var lines: [String] {
        Array(storage[head...] + storage[..<head])
    }

    public var count: Int { storage.count }

    /// Plain text for "Copy log", noting how many earlier lines were dropped.
    public var text: String {
        let body = lines.joined(separator: "\n")
        guard droppedCount > 0 else { return body }
        return "[\(droppedCount) earlier line\(droppedCount == 1 ? "" : "s") not kept]\n" + body
    }
}
