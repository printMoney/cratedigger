import Foundation

public enum HTTPError: Error, Equatable, CustomStringConvertible {
    case status(Int, URL)
    case noRedirect(URL)

    public var description: String {
        switch self {
        case let .status(code, url): localized("HTTP \(code) from \(url.host() ?? url.absoluteString)")
        case let .noRedirect(url): localized("no download link found at \(url.host() ?? url.absoluteString)")
        }
    }
}

/// The few HTTP operations the tool manager needs (a fake one serves local files in tests).
public protocol HTTPClient: Sendable {
    /// Target of a redirect (3xx), without following it; nil when there is none.
    func redirectLocation(of url: URL) async throws -> URL?
    func data(from url: URL) async throws -> Data
    /// Downloads to `destination`, resuming a partial file when the server allows it.
    /// `progress` gets (bytes received, total bytes if known).
    func download(from url: URL, to destination: URL, progress: @escaping @Sendable (Int64, Int64?) -> Void) async throws
    /// Size from the HTTP headers (for onboarding), nil if the server doesn't say.
    func contentLength(of url: URL) async throws -> Int64?
}

/// `URLSession` implementation. Sends a generic user agent and nothing about the user.
public struct URLSessionHTTPClient: HTTPClient {
    public var userAgent: String
    public var retries: Int

    public init(userAgent: String = "\(AppInfo.name)/\(AppInfo.kitVersion)", retries: Int = 3) {
        self.userAgent = userAgent
        self.retries = retries
    }

    func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    public func redirectLocation(of url: URL) async throws -> URL? {
        // GET, not HEAD: some mirrors answer HEAD with 404 (seen on martin-riedl.de).
        let (_, response) = try await URLSession.shared.data(for: request(url), delegate: NoRedirects())
        guard let http = response as? HTTPURLResponse, (300..<400).contains(http.statusCode),
              let location = http.value(forHTTPHeaderField: "Location") else { return nil }
        return URL(string: location, relativeTo: url)?.absoluteURL
    }

    public func data(from url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request(url))
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw HTTPError.status(http.statusCode, url)
        }
        return data
    }

    public func contentLength(of url: URL) async throws -> Int64? {
        // A one-byte range request: works where HEAD doesn't; the total is in Content-Range.
        var request = request(url)
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { return nil }
        if let range = http.value(forHTTPHeaderField: "Content-Range"), let total = range.split(separator: "/").last, let size = Int64(total) {
            return size
        }
        return http.statusCode == 200 && http.expectedContentLength > 0 ? http.expectedContentLength : nil
    }

    public func download(from url: URL, to destination: URL, progress: @escaping @Sendable (Int64, Int64?) -> Void) async throws {
        var attempt = 0
        var restarted = false
        while true {
            do {
                try await downloadOnce(from: url, to: destination, progress: progress)
                return
            } catch HTTPError.status(416, _) where !restarted {
                // "Range not satisfiable": the partial file is complete or stale. Start over.
                try? FileManager.default.removeItem(at: destination)
                restarted = true
            } catch let error where attempt < retries && Self.isTransient(error) {
                attempt += 1
                try await Task.sleep(for: .seconds(attempt * 2))
            }
        }
    }

    /// Worth another try: network hiccups and server-side trouble (5xx, 429).
    static func isTransient(_ error: any Error) -> Bool {
        if let error = error as? URLError { return error.code != .cancelled }
        if case let HTTPError.status(code, _) = error { return code == 429 || (500..<600).contains(code) }
        return false
    }

    func downloadOnce(from url: URL, to destination: URL, progress: @escaping @Sendable (Int64, Int64?) -> Void) async throws {
        try Task.checkCancellation()
        let existing = ((try? FileManager.default.attributesOfItem(atPath: destination.path))?[.size] as? NSNumber)?.int64Value ?? 0
        var request = request(url)
        if existing > 0 { request.setValue("bytes=\(existing)-", forHTTPHeaderField: "Range") }
        let writer = FileWriter(destination: destination, offset: existing, progress: progress)
        let session = URLSession(configuration: .ephemeral, delegate: writer, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.dataTask(with: request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                writer.start(continuation)
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }
}

/// Stops URLSession from following redirects so the Location header can be read.
final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}

/// Streams a data task into a file (appending after a 206 Partial Content), reporting progress.
/// All callbacks arrive on the session's serial delegate queue.
final class FileWriter: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let destination: URL
    var offset: Int64
    let progress: @Sendable (Int64, Int64?) -> Void
    var handle: FileHandle?
    var received: Int64 = 0
    var expected: Int64?
    var failure: (any Error)?
    var continuation: CheckedContinuation<Void, any Error>?
    /// The task's result when it ended before `start` (a task cancelled before it
    /// started still reports completion).
    var outcome: Result<Void, any Error>?
    let lock = NSLock()

    init(destination: URL, offset: Int64, progress: @escaping @Sendable (Int64, Int64?) -> Void) {
        self.destination = destination
        self.offset = offset
        self.progress = progress
    }

    func start(_ continuation: CheckedContinuation<Void, any Error>) {
        let early = lock.withLock { () -> Result<Void, any Error>? in
            if let outcome { return outcome }
            self.continuation = continuation
            return nil
        }
        if let early { continuation.resume(with: early) }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else { completionHandler(.cancel); return }
        do {
            switch http.statusCode {
            case 206:
                break // resume: append
            case 200:
                offset = 0 // the server sent everything: start over
            default:
                failure = HTTPError.status(http.statusCode, http.url ?? destination)
                completionHandler(.cancel)
                return
            }
            if offset == 0 || !FileManager.default.fileExists(atPath: destination.path) {
                offset = 0
                FileManager.default.createFile(atPath: destination.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: destination)
            try handle.truncate(atOffset: UInt64(offset))
            try handle.seekToEnd()
            self.handle = handle
            received = offset
            expected = http.expectedContentLength > 0 ? offset + http.expectedContentLength : nil
            progress(received, expected)
            completionHandler(.allow)
        } catch {
            failure = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do {
            try handle?.write(contentsOf: data)
            received += Int64(data.count)
            progress(received, expected)
        } catch {
            failure = error
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        try? handle?.close()
        handle = nil
        let result: Result<Void, any Error>
        if let failure {
            result = .failure(failure)
        } else if let error {
            result = .failure(error)
        } else if let expected, received != expected {
            result = .failure(URLError(.networkConnectionLost))
        } else {
            result = .success(())
        }
        let continuation = lock.withLock { () -> CheckedContinuation<Void, any Error>? in
            outcome = result
            defer { self.continuation = nil }
            return self.continuation
        }
        continuation?.resume(with: result)
    }
}
