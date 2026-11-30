import Foundation

/// Keeps a download from touching a file that already has its name (M4 review): yt-dlp
/// takes such a file for "already downloaded", converts it and rewrites its tags.
public enum NameCheck {
    public enum Verdict: Equatable, Sendable {
        case free
        /// Use this name (no extension) instead.
        case use(String)
        /// This very download is already there: replace it only if the user wants that.
        case existing(file: String)
    }

    /// What the check knows about files (the disk, or a test's idea of it).
    public struct Files: Sendable {
        public var exists: @Sendable (String) -> Bool
        public var whereFrom: @Sendable (String) -> [String]

        public init(exists: @escaping @Sendable (String) -> Bool, whereFrom: @escaping @Sendable (String) -> [String]) {
            self.exists = exists
            self.whereFrom = whereFrom
        }

        public static let disk = Files(exists: { FileManager.default.fileExists(atPath: $0) }, whereFrom: { WhereFroms.get(from: $0) ?? [] })
    }

    private enum Occupant {
        case none, sameDownload(String), samePageOtherPreset, other
    }

    /// `predicted`: the full path yt-dlp would use (its extension may still change).
    public static func check(_ request: JobRequest, predicted: String, itemID: String?, page: String?, jobs: [DownloadJob],
                             files: Files = .disk) -> Verdict {
        let path = predicted as NSString
        let folder = path.deletingLastPathComponent
        let base = (path.lastPathComponent as NSString).deletingPathExtension
        let labelled = "\(base) (\(request.format.nameLabel(request.options)))"
        let withID = itemID.map { "\(base) [\($0)]" }
        var queue = [base]
        var tried: Set<String> = []
        var number = 2
        while tried.count < 60 {
            let name = queue.isEmpty ? "\(base) (\(number))" : queue.removeFirst()
            if queue.isEmpty, name.hasSuffix("(\(number))") { number += 1 }
            guard tried.insert(name.lowercased()).inserted else { continue }
            switch occupant(folder + "/" + name, request: request, itemID: itemID, page: page, jobs: jobs, files: files) {
            case .none: return name == base ? .free : .use(name)
            case let .sameDownload(file): return .existing(file: file)
            case .samePageOtherPreset: queue.append(labelled)
            case .other: if let withID { queue.append(withID) }
            }
        }
        return .use("\(base) \(UUID().uuidString.prefix(8))")
    }

    private static func occupant(_ name: String, request: JobRequest, itemID: String?, page: String?, jobs: [DownloadJob], files: Files) -> Occupant {
        // A download that will get this name soon.
        if let waiting = jobs.first(where: { !$0.state.isFinished && $0.request.expectedFile?.lowercased() == name.lowercased() }),
           !Set(waiting.request.format.finalExtensions(waiting.request.options)).isDisjoint(with: request.format.finalExtensions(request.options)) {
            return waiting.request.url == request.url ? .samePageOtherPreset : .other
        }
        for ext in request.format.finalExtensions(request.options) {
            let file = name + "." + ext
            guard files.exists(file) else { continue }
            for job in jobs {
                guard let item = job.finished.last(where: { $0.filepath == file }) else { continue }
                let samePage = (itemID != nil && item.id == itemID) || (page != nil && item.page == page) || job.request.url == request.url
                guard samePage else { return .other }
                return job.request.format == request.format ? .sameDownload(file) : .samePageOtherPreset
            }
            // Not in the Library: only its "Where from" tells.
            let from = files.whereFrom(file)
            return from.contains(request.url.absoluteString) || (page.map(from.contains) ?? false) ? .sameDownload(file) : .other
        }
        return .none
    }
}

/// "Download Again as …" for a finished file (SPEC §14): next to the old file, under the
/// same name, and never over a different one.
public enum Redownload {
    /// nil: the link this file came from isn't known any more.
    public static func request(for item: FinishedItem, in job: DownloadJob, as format: OutputFormat, options: DownloadOptions,
                               jobs: [DownloadJob], files: NameCheck.Files = .disk) -> JobRequest? {
        guard let url = item.redownloadURL(in: job, files: files) else { return nil }
        var options = options
        options.filters = FilterOptions()
        let file = URL(filePath: item.filepath)
        var request = JobRequest(url: url, kind: .single, site: URLClassifier.classify(url: url).site, format: format, options: options,
                                 destinationFolder: file.deletingLastPathComponent().path, sourceIsLossless: job.request.sourceIsLossless)
        switch NameCheck.check(request, predicted: item.filepath, itemID: item.id, page: item.page, jobs: jobs, files: files) {
        case .free: request.fileName = file.deletingPathExtension().lastPathComponent
        case let .use(name): request.fileName = name
        case let .existing(old): request.replaces = old
        }
        if let name = request.fileName { request.expectedFile = request.destinationFolder + "/" + name }
        return request
    }
}

public extension FinishedItem {
    /// The page to download this file from again: its own page, never a whole list. Files
    /// from before pages were recorded fall back to "Where from" (which other programs can
    /// write, so only http(s) single pages count), the video ID and the link of a single download.
    func redownloadURL(in job: DownloadJob, files: NameCheck.Files = .disk) -> URL? {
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
