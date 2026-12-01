import CryptoKit
import Foundation

/// A downloadable tool version with its published checksum.
public struct ToolRelease: Sendable, Equatable {
    public var kind: ToolKind
    public var version: String
    public var downloadURL: URL
    /// Lowercase hex SHA-256 from the publisher's checksum file.
    public var sha256: String

    public init(kind: ToolKind, version: String, downloadURL: URL, sha256: String) {
        self.kind = kind
        self.version = version
        self.downloadURL = downloadURL
        self.sha256 = sha256.lowercased()
    }
}

public enum ToolSourceError: Error, Equatable, CustomStringConvertible {
    case unrecognisedRelease(ToolKind, String)
    case missingChecksum(ToolKind, String)

    public var description: String {
        switch self {
        case let .unrecognisedRelease(kind, detail): localized("\(kind.displayName): unexpected release link (\(detail))")
        case let .missingChecksum(kind, asset): localized("\(kind.displayName): no checksum published for \(asset)")
        }
    }
}

/// Where each tool comes from (SPEC §12). Latest versions are read from redirects
/// (no GitHub API, so no rate limit); every download has a published SHA-256.
public enum ToolSources {
    static let ytDlpStableRepo = "yt-dlp/yt-dlp"
    static let ytDlpNightlyRepo = "yt-dlp/yt-dlp-nightly-builds"
    static let ytDlpAsset = "yt-dlp_macos.zip"
    static let denoRepo = "denoland/deno"
    static let denoAsset = "deno-aarch64-apple-darwin.zip"

    static func martinRiedlLatest(_ kind: ToolKind) -> URL {
        URL(string: "https://ffmpeg.martin-riedl.de/redirect/latest/macos/arm64/release/\(kind.rawValue).zip")!
    }

    public static func latest(_ kind: ToolKind, channel: UpdateChannel = .stable, client: any HTTPClient) async throws -> ToolRelease {
        switch kind {
        case .ytDlp:
            let repo = channel == .nightly ? ytDlpNightlyRepo : ytDlpStableRepo
            let tag = try await githubLatestTag(repo, kind: kind, client: client)
            let base = "https://github.com/\(repo)/releases/download/\(tag)/"
            let sums = String(decoding: try await client.data(from: URL(string: base + "SHA2-256SUMS")!), as: UTF8.self)
            guard let sha = checksum(for: ytDlpAsset, in: sums) else { throw ToolSourceError.missingChecksum(kind, ytDlpAsset) }
            return ToolRelease(kind: kind, version: tag, downloadURL: URL(string: base + ytDlpAsset)!, sha256: sha)
        case .ffmpeg, .ffprobe:
            let latest = martinRiedlLatest(kind)
            guard let location = try await client.redirectLocation(of: latest) else { throw HTTPError.noRedirect(latest) }
            guard let version = martinRiedlVersion(from: location) else {
                throw ToolSourceError.unrecognisedRelease(kind, location.path)
            }
            let sums = String(decoding: try await client.data(from: URL(string: location.absoluteString + ".sha256")!), as: UTF8.self)
            guard let sha = checksum(for: location.lastPathComponent, in: sums) else {
                throw ToolSourceError.missingChecksum(kind, location.lastPathComponent)
            }
            return ToolRelease(kind: kind, version: version, downloadURL: location, sha256: sha)
        case .deno:
            let tag = try await githubLatestTag(denoRepo, kind: kind, client: client)
            let asset = URL(string: "https://github.com/\(denoRepo)/releases/download/\(tag)/\(denoAsset)")!
            let sums = String(decoding: try await client.data(from: URL(string: asset.absoluteString + ".sha256sum")!), as: UTF8.self)
            guard let sha = checksum(for: denoAsset, in: sums) else { throw ToolSourceError.missingChecksum(kind, denoAsset) }
            let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            return ToolRelease(kind: kind, version: version, downloadURL: asset, sha256: sha)
        }
    }

    static func githubLatestTag(_ repo: String, kind: ToolKind, client: any HTTPClient) async throws -> String {
        let latest = URL(string: "https://github.com/\(repo)/releases/latest")!
        guard let location = try await client.redirectLocation(of: latest) else { throw HTTPError.noRedirect(latest) }
        guard let tag = releaseTag(from: location) else { throw ToolSourceError.unrecognisedRelease(kind, location.path) }
        return tag
    }

    /// ".../releases/tag/2026.10.26" → "2026.10.26".
    static func releaseTag(from location: URL) -> String? {
        let parts = location.pathComponents
        guard let index = parts.lastIndex(of: "tag"), index + 1 < parts.count else { return nil }
        let tag = parts[index + 1]
        return tag.isEmpty ? nil : tag
    }

    /// ".../download/macos/arm64/1795207104_9.1/ffmpeg.zip" → "9.1".
    static func martinRiedlVersion(from location: URL) -> String? {
        let parts = location.pathComponents
        guard parts.count >= 2 else { return nil }
        let build = parts[parts.count - 2]
        guard let underscore = build.lastIndex(of: "_") else { return nil }
        let version = build[build.index(after: underscore)...]
        return version.isEmpty ? nil : String(version)
    }

    /// Finds "<sha256>  <name>" (or "<sha256> *<name>") in a checksum file.
    static func checksum(for asset: String, in text: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            guard fields.count >= 2 else { continue }
            var name = String(fields[fields.count - 1])
            if name.hasPrefix("*") { name.removeFirst() }
            let hash = fields[0].lowercased()
            if name == asset, hash.count == 64, hash.allSatisfy(\.isHexDigit) { return hash }
        }
        return nil
    }
}

public enum Checksums {
    /// SHA-256 of a file, read in 1 MB chunks.
    public static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
