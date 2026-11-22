import CratediggerKit
import Foundation

// Developer CLI that drives the same engine as the app (used by smoke tests).
// Honors CRATEDIGGER_HOME, so test runs never touch the real tools folder.
let arguments = Array(CommandLine.arguments.dropFirst())
let usage = """
usage: cdctl --version
       cdctl cover [--mode auto|square|original] <image>…
       cdctl tools install [--channel stable|nightly] [yt-dlp|ffmpeg|ffprobe|deno …]
       cdctl tools versions [--homebrew]
       cdctl tools updates [--force]
       cdctl tools sizes

"""

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

func megabytes(_ bytes: Int64) -> String {
    String(format: "%.1f MB", Double(bytes) / 1_000_000)
}

/// Prints install progress, at most one line per 10 % per tool.
final class ProgressPrinter: @unchecked Sendable {
    private let lock = NSLock()
    private var lastStep: [ToolKind: Int] = [:]

    func handle(_ event: ToolInstallEvent) {
        lock.withLock {
            switch event {
            case let .resolving(kind): print("\(kind.displayName): looking up the latest version")
            case let .downloading(kind, received, expected):
                guard let expected, expected > 0 else { return }
                let step = Int(Double(received) / Double(expected) * 10)
                guard step != lastStep[kind] else { return }
                lastStep[kind] = step
                print("\(kind.displayName): downloading \(step * 10)% of \(megabytes(expected))")
            case let .verifying(kind): print("\(kind.displayName): checking SHA-256")
            case let .installing(kind): print("\(kind.displayName): unpacking and test-running")
            case let .installed(kind, version): print("\(kind.displayName): installed \(version)")
            case let .failed(kind, message): print("\(kind.displayName): FAILED – \(message)")
            }
        }
    }
}

func toolsCommand(_ rest: [String]) async {
    let manager = ToolManager(paths: .standard())
    switch rest.first {
    case "install":
        var channel: UpdateChannel?
        var kinds: [ToolKind] = []
        var index = 1
        while index < rest.count {
            if rest[index] == "--channel", index + 1 < rest.count {
                guard let parsed = UpdateChannel(rawValue: rest[index + 1]) else { fail("unknown channel \(rest[index + 1])") }
                channel = parsed
                index += 2
                continue
            }
            guard let kind = ToolKind(rawValue: rest[index]) else { fail("unknown tool \(rest[index])") }
            kinds.append(kind)
            index += 1
        }
        print("tools folder: \(manager.paths.tools.path)")
        let printer = ProgressPrinter()
        do {
            let installed = try await manager.install(kinds.isEmpty ? ToolKind.allCases : kinds, channel: channel) { printer.handle($0) }
            print("installed: " + installed.keys.sorted { $0.rawValue < $1.rawValue }.map { "\($0.displayName) \(installed[$0]!)" }.joined(separator: ", "))
        } catch {
            fail("install failed:\n\(error)")
        }
    case "versions":
        let location: ToolLocation = rest.contains("--homebrew") ? .homebrew : .managed
        var allRun = true
        for status in await manager.status(location: location) {
            allRun = allRun && status.runs
            print("\(status.kind.displayName.padding(toLength: 8, withPad: " ", startingAt: 0)) \((status.version ?? "–").padding(toLength: 18, withPad: " ", startingAt: 0)) \(status.detail.padding(toLength: 14, withPad: " ", startingAt: 0)) \(status.path)")
        }
        exit(allRun ? 0 : 1)
    case "updates":
        do {
            let updates = try await manager.availableUpdates(force: rest.contains("--force"))
            if updates.isEmpty { print("everything is up to date (or checked within the last day; use --force)") }
            for update in updates {
                print("\(update.kind.displayName): \(update.installedVersion ?? "not installed") → \(update.release.version)")
            }
        } catch {
            fail("update check failed: \(error)")
        }
    case "sizes":
        do {
            let releases = try await manager.latestReleases()
            let sizes = await manager.downloadSizes(of: releases)
            for release in releases {
                print("\(release.kind.displayName) \(release.version): \(sizes[release.kind].map(megabytes) ?? "size unknown") from \(release.downloadURL.host() ?? "")")
            }
            print("total: \(megabytes(sizes.values.reduce(0, +)))")
        } catch {
            fail("lookup failed: \(error)")
        }
    default:
        fail(usage, code: 64)
    }
}

switch arguments.first {
case "--version":
    print("cdctl \(AppInfo.kitVersion) (\(AppInfo.name))")
case "cover", "--cover":
    // "--cover" lets cdctl stand in for the app as yt-dlp's cover hook in smoke runs.
    exit(CoverCLI.run(arguments: Array(arguments.dropFirst())))
case "tools":
    await toolsCommand(Array(arguments.dropFirst()))
default:
    fail(usage, code: 64)
}
