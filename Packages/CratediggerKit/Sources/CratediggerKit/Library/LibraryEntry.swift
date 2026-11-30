import Foundation

/// One finished file, as the Library shows it (SPEC §14: title, artist, kind, format,
/// size, date, folder).
public struct LibraryEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let jobID: UUID
    public let title: String
    public let artist: String
    public let mode: MediaMode
    public let format: String
    public let size: Int64
    public let quality: String
    public let date: Date
    public let file: URL

    public var kind: String { mode == .music ? "Music" : "Video" }
    public var folder: String { file.deletingLastPathComponent().lastPathComponent }

    public init(_ item: FinishedItem, in job: DownloadJob) {
        id = "\(job.id)-\(item.filepath)"
        jobID = job.id
        file = URL(filePath: item.filepath)
        let name = Self.nameParts(of: file)
        title = item.tagTitle ?? name.title ?? item.title
        artist = item.artist ?? name.artist ?? ""
        mode = job.request.format.mode
        format = (item.ext ?? file.pathExtension).uppercased()
        size = item.size ?? 0
        quality = item.badge ?? ""
        date = item.finishedAt ?? job.finishedAt ?? job.createdAt
    }

    /// Every finished file, also from lists that were paused, cancelled or are still running.
    public static func all(in jobs: [DownloadJob]) -> [LibraryEntry] {
        jobs.flatMap { job in job.finished.map { LibraryEntry($0, in: job) } }
    }

    public func matches(_ search: String) -> Bool {
        search.isEmpty || [title, artist, folder, file.lastPathComponent].contains { $0.localizedCaseInsensitiveContains(search) }
    }

    /// "243 - Artist - Title.m4a" → Artist, Title. Only a fallback: the file's tags win.
    static func nameParts(of file: URL) -> (artist: String?, title: String?) {
        var name = file.deletingPathExtension().lastPathComponent
        if let number = name.range(of: #"^\d+ - "#, options: .regularExpression) { name.removeSubrange(number) }
        guard !name.isEmpty else { return (nil, nil) }
        guard let separator = name.range(of: " - ") else { return (nil, name) }
        return (String(name[..<separator.lowerBound]), String(name[separator.upperBound...]))
    }
}

public extension FinishedItem {
    /// The page to download this file from again: its own page, never the whole list.
    /// Files from before pages were recorded fall back to "Where from" (which other
    /// programs can write, so only http(s) counts) and to the link of a single download.
    func redownloadURL(in job: DownloadJob) -> URL? {
        let candidates = [page].compactMap { $0 } + (WhereFroms.get(from: filepath) ?? [])
            + (job.request.kind.isCollection ? [] : [job.request.url.absoluteString])
        return candidates.lazy.compactMap(URL.init(string:)).first { ["http", "https"].contains($0.scheme?.lowercased() ?? "") && $0.host() != nil }
    }
}
