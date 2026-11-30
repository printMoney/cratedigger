import Foundation

/// What the naming code knows about files (the disk, or a test's idea of it).
public struct FileLookup: Sendable {
    public var exists: @Sendable (String) -> Bool
    public var whereFrom: @Sendable (String) -> [String]

    public init(exists: @escaping @Sendable (String) -> Bool, whereFrom: @escaping @Sendable (String) -> [String]) {
        self.exists = exists
        self.whereFrom = whereFrom
    }

    public static let disk = FileLookup(exists: { FileManager.default.fileExists(atPath: $0) }, whereFrom: { WhereFroms.get(from: $0) ?? [] })
}

/// Is this very download (same page, same preset) already in the folder? Only used to ask
/// before replacing it: names never clash, see `Placement`.
public enum NameCheck {
    /// `predicted`: the full path yt-dlp would use (its extension may still change).
    public static func sameDownload(_ request: JobRequest, predicted: String, itemID: String?, page: String?, jobs: [DownloadJob],
                                    files: FileLookup = .disk) -> String? {
        let base = (predicted as NSString).deletingPathExtension
        for ext in request.format.finalExtensions(request.options) {
            let file = base + "." + ext
            guard files.exists(file) else { continue }
            for job in jobs {
                guard let item = job.finished.last(where: { $0.filepath == file }) else { continue }
                let samePage = (itemID != nil && item.id == itemID) || (page != nil && item.page == page) || job.request.url == request.url
                return samePage && job.request.format == request.format ? file : nil
            }
            // Not in the Library: only its "Where from" tells.
            let from = files.whereFrom(file)
            return from.contains(request.url.absoluteString) || (page.map(from.contains) ?? false) ? file : nil
        }
        return nil
    }
}

/// "Download Again as …" for a finished file (SPEC §14): next to the old file, under the
/// same name, and only ever replacing that very file.
public enum Redownload {
    /// nil: the link this file came from isn't known any more.
    public static func request(for item: FinishedItem, in job: DownloadJob, as format: OutputFormat, options: DownloadOptions,
                               files: FileLookup = .disk) -> JobRequest? {
        guard let url = item.redownloadURL(in: job, files: files) else { return nil }
        var options = options
        options.filters = FilterOptions()
        let file = URL(filePath: item.filepath)
        var request = JobRequest(url: url, kind: .single, site: URLClassifier.classify(url: url).site, format: format, options: options,
                                 destinationFolder: file.deletingLastPathComponent().path, sourceIsLossless: job.request.sourceIsLossless)
        // A page can hold several items (archive.org, pages with players): only this one.
        request.onlyID = item.id
        request.fileName = file.deletingPathExtension().lastPathComponent
        if format == job.request.format, format.finalExtensions(options).contains(file.pathExtension.lowercased()), files.exists(item.filepath) {
            request.replaces = item.filepath
        }
        // Its place in an album or archive, which its own page doesn't know.
        if format.mode == .music, job.request.format.mode == .music, job.request.kind.isCollection || job.request.explicitNumber != nil {
            request.literalTags = item.tags
        }
        return request
    }

    /// The very same download that is already waiting or running.
    public static func queued(_ request: JobRequest, in jobs: [DownloadJob]) -> UUID? {
        jobs.first { job in
            !job.state.isFinished && job.request.url == request.url && job.request.format == request.format
                && (job.request.onlyID == nil || request.onlyID == nil || job.request.onlyID == request.onlyID)
        }?.id
    }
}

public extension FinishedItem {
    /// The page to download this file from again: its own page, never a whole list. Files
    /// from before pages were recorded fall back to "Where from" (which other programs can
    /// write, so only http(s) single pages count), the video ID and the link of a single download.
    func redownloadURL(in job: DownloadJob, files: FileLookup = .disk) -> URL? {
        var candidates = [page].compactMap { $0 } + files.whereFrom(filepath)
        if job.request.site == .youtube, id.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil {
            candidates.append("https://www.youtube.com/watch?v=\(id)")
        }
        if !job.request.kind.isCollection { candidates.append(job.request.url.absoluteString) }
        return candidates.lazy.compactMap(URL.init(string:)).first { url in
            guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host() != nil else { return false }
            let kind = URLClassifier.classify(url: url).kind
            return kind == .single || kind == .unknown
        }
    }
}
