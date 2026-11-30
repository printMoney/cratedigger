import AVFoundation
import Foundation
import VideoToolbox

/// Finder's "Where from" (SPEC §7): written by the app after `YTDLP_DONE`, best effort.
/// (yt-dlp's `--xattrs` fails the whole item on volumes without xattr support.)
public enum WhereFroms {
    static let attribute = "com.apple.metadata:kMDItemWhereFroms"

    @discardableResult
    public static func set(_ sources: [String], on path: String) -> Bool {
        guard !sources.isEmpty,
              let data = try? PropertyListSerialization.data(fromPropertyList: sources, format: .binary, options: 0) else { return false }
        return data.withUnsafeBytes { buffer in
            setxattr(path, attribute, buffer.baseAddress, buffer.count, 0, 0) == 0
        }
    }

    public static func get(from path: String) -> [String]? {
        let size = getxattr(path, attribute, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { getxattr(path, attribute, $0.baseAddress, size, 0, 0) }
        guard read == size else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String]
    }
}

/// "Plays on this Mac" check for MP4 downloads (SPEC §7): if QuickTime can't play it,
/// the app says so and offers the Original preset.
public enum Playability {
    public static func isPlayable(_ file: URL) async -> Bool {
        let asset = AVURLAsset(url: file)
        return (try? await asset.load(.isPlayable)) ?? false
    }
}

/// Keeps the Mac awake while anything downloads (SPEC §5); released when idle.
public final class KeepAwake: @unchecked Sendable {
    private let lock = NSLock()
    private var activity: (any NSObjectProtocol)?
    private var users = 0

    public init() {}

    public func begin() {
        lock.withLock {
            users += 1
            guard activity == nil else { return }
            activity = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .userInitiated],
                                                             reason: "Downloading with \(AppInfo.name)")
        }
    }

    public func end() {
        lock.withLock {
            users = max(0, users - 1)
            guard users == 0, let activity else { return }
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }

    public var isActive: Bool { lock.withLock { activity != nil } }
}

/// Free space and size estimates (SPEC §5: warn before a big job).
public enum DiskSpace {
    /// Bytes available for important data on the volume holding `folder` (or its nearest existing parent).
    public static func available(at folder: URL) -> Int64? {
        var url = folder
        while !FileManager.default.fileExists(atPath: url.path), url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
        }
        return (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
    }

    /// Rough output size: duration × bitrate of the preset (lossless and video are estimates).
    public static func estimate(duration seconds: Double, format: OutputFormat, sourceBitrateKbps: Double? = nil) -> Int64 {
        let kbps: Double = switch format {
        case .m4a: max(sourceBitrateKbps ?? 256, 128)
        case .originalAudio: sourceBitrateKbps ?? 160
        case .mp3: 320
        case .lossless: 1400 // ALAC of YouTube's Opus, measured
        case .mp4: 4000
        case .originalVideo: 6000
        }
        return Int64(seconds * kbps * 1000 / 8)
    }
}

/// What this Mac can do.
public enum Capabilities {
    /// AV1 hardware decoding (M3 and later): unlocks 1440p/4K in the MP4 preset (SPEC §7).
    public static var hardwareAV1: Bool {
        VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)
    }
}
