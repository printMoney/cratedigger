import Foundation

/// A download as the user confirmed it, before it enters the queue.
public struct PlannedDownload: Sendable, Equatable {
    public var request: JobRequest
    public var probe: ProbeResult?
    public var title: String

    public init(request: JobRequest, probe: ProbeResult? = nil, title: String? = nil) {
        self.request = request
        self.probe = probe
        // A channel's tab title ("… - Videos") is just the channel's name in the queue.
        self.title = title ?? probe.map { request.kind.isCollection ? FolderNaming.stripTabSuffix($0.title) : $0.title } ?? request.url.absoluteString
    }

    public var entryIDs: [String]? {
        guard case let .collection(collection)? = probe else { return nil }
        return collection.entries.map(\.id)
    }
}

/// The checks before downloads enter the queue (SPEC §5: never duplicate, enough space).
public enum Intake {
    public struct Again: Sendable, Equatable {
        public var planned: PlannedDownload
        public var date: Date

        public init(planned: PlannedDownload, date: Date) {
            self.planned = planned
            self.date = date
        }
    }

    public struct Review: Sendable, Equatable {
        /// Already in the queue: show these instead.
        public var inQueue: [UUID] = []
        public var ready: [PlannedDownload] = []
        /// Downloaded before: ask.
        public var again: [Again] = []
    }

    public static func review(_ planned: [PlannedDownload], jobs: [DownloadJob]) -> Review {
        var review = Review()
        var seen: Set<String> = []
        for plan in planned {
            // The same link twice in one paste is one download.
            guard seen.insert("\(plan.request.format.rawValue) \(plan.request.url.absoluteString)").inserted else { continue }
            switch DuplicateCheck.check(plan.request.url, format: plan.request.format, in: jobs) {
            case let .inQueue(id): review.inQueue.append(id)
            case let .downloaded(_, date): review.again.append(Again(planned: plan, date: date))
            case .none: review.ready.append(plan)
            }
        }
        return review
    }

    public struct Shortage: Sendable, Equatable {
        public var needed: Int64
        public var available: Int64
    }

    /// All downloads together (they run at the same time), with 10 % to spare.
    public static func shortage(for planned: [PlannedDownload], available: (URL) -> Int64?, archived: (JobRequest) -> Set<String>) -> Shortage? {
        let needed = planned.compactMap { SizeEstimate.bytes($0.request, $0.probe, archived: archived($0.request)) }.reduce(0, +)
        guard needed > 0 else { return nil }
        let free = planned.compactMap { available(URL(filePath: $0.request.destinationFolder, directoryHint: .isDirectory)) }.min()
        guard let free, Double(free) < Double(needed) * 1.1 else { return nil }
        return Shortage(needed: needed, available: free)
    }
}

/// Duration × bitrate of what will really download (SPEC §5).
public enum SizeEstimate {
    public static func bytes(_ request: JobRequest, _ probe: ProbeResult?, archived: Set<String> = []) -> Int64? {
        let format = ArgumentBuilder.effectiveFormat(for: request)
        switch probe {
        case let .item(item)?:
            // The source's size only tells something when it is kept as it is.
            if let size = item.filesize, !QualityVerdict.predict(for: item, format: format).isReencode, format != .lossless { return size }
            return item.duration.map { DiskSpace.estimate(duration: $0, format: format, sourceBitrateKbps: converts(item, format) ? nil : item.abr) }
        case let .collection(collection)?:
            // Of a list of lists only the albums are known, not their tracks.
            guard !request.isListOfLists else { return nil }
            let wanted = wantedEntries(collection, request.options.filters, archived: archived)
            let known = (wanted.isEmpty ? collection.entries : wanted).compactMap(\.duration)
            let average = known.isEmpty ? 240 : known.reduce(0, +) / Double(known.count)
            var count = collection.entries.isEmpty ? collection.entryCount : wanted.count
            if let max = request.options.filters.maxDownloads, max > 0 { count = min(count, max) }
            return DiskSpace.estimate(duration: average * Double(count), format: format)
        case nil:
            return nil
        }
    }

    private static func converts(_ item: ProbeItem, _ format: OutputFormat) -> Bool {
        QualityVerdict.predict(for: item, format: format).isReencode
    }

    /// The entries the filters leave, as far as the list tells (dates are known only later).
    static func wantedEntries(_ collection: ProbeCollection, _ filters: FilterOptions, archived: Set<String>) -> [ProbeEntry] {
        let picked = filters.selectedIDs.map(Set.init)
        return collection.entries.filter { entry in
            if picked?.contains(entry.id) == false || archived.contains(entry.id) { return false }
            if let duration = entry.duration {
                if let shortest = filters.minDuration, shortest > 0, duration < Double(shortest) { return false }
                if let longest = filters.maxDuration, longest > 0, duration > Double(longest) { return false }
            }
            if let title = entry.title {
                if let text = filters.titleContains, !text.isEmpty, !title.localizedCaseInsensitiveContains(text) { return false }
                if let text = filters.titleExcludes, !text.isEmpty, title.localizedCaseInsensitiveContains(text) { return false }
            }
            return true
        }
    }
}
