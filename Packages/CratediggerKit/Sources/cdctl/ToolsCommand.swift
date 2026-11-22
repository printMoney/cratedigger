import CratediggerKit
import Foundation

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
        let printer = ToolProgressPrinter()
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
        let check = await manager.checkForUpdates(force: rest.contains("--force"))
        guard check.performed else {
            print("checked within the last day (use --force)")
            exit(0)
        }
        if check.updates.isEmpty && check.failures.isEmpty { print("everything is up to date") }
        for update in check.updates {
            print("\(update.kind.displayName): \(update.installedVersion ?? "not installed") → \(update.release.version)")
        }
        for (kind, message) in check.failures.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            print("\(kind.displayName): couldn't check – \(message)")
        }
        exit(check.failures.isEmpty ? 0 : 1)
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
