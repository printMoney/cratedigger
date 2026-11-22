import CratediggerKit
import Foundation
import Observation

/// The app's view of its helper tools: first-run install, versions, updates (SPEC §12).
@Observable
final class ToolsModel {
    enum Phase: Equatable {
        case waiting
        case downloading(Double?)
        case verifying
        case installing
        case done(String)
        case failed(String)
    }

    struct Row: Identifiable, Equatable {
        let kind: ToolKind
        var version: String?
        var size: Int64?
        var phase: Phase = .waiting
        var id: ToolKind { kind }
    }

    let manager: ToolManager
    private(set) var rows: [Row] = ToolKind.allCases.map { Row(kind: $0) }
    private(set) var statuses: [ToolStatus] = []
    private(set) var isInstalling = false
    private(set) var isChecking = false
    private(set) var installError: String?
    private(set) var updateMessage: String?
    private(set) var lastUpdateCheck: Date?
    /// Shows the first-run sheet.
    var needsOnboarding = false

    var location: ToolLocation {
        didSet {
            UserDefaults.standard.set(location.rawValue, forKey: "toolLocation")
            Task { await refresh() }
        }
    }

    var autoUpdate: Bool {
        didSet { UserDefaults.standard.set(autoUpdate, forKey: "autoUpdateTools") }
    }

    private(set) var channel: UpdateChannel = .stable

    init(manager: ToolManager = ToolManager()) {
        self.manager = manager
        location = ToolLocation(rawValue: UserDefaults.standard.string(forKey: "toolLocation") ?? "") ?? .managed
        autoUpdate = UserDefaults.standard.object(forKey: "autoUpdateTools") as? Bool ?? true
    }

    var toolPaths: ToolPaths { manager.toolPaths(location) }
    var toolsFolder: URL { manager.paths.tools }
    var allRunning: Bool { !statuses.isEmpty && statuses.allSatisfy(\.runs) }
    var totalDownloadSize: Int64? {
        let sizes = rows.compactMap(\.size)
        return sizes.count == rows.count ? sizes.reduce(0, +) : nil
    }

    /// True when all four tools exist in /opt/homebrew/bin.
    var homebrewAvailable: Bool {
        ToolKind.allCases.allSatisfy { FileManager.default.isExecutableFile(atPath: ToolPaths.homebrew.path(for: $0)) }
    }

    // MARK: - Launch

    /// At launch: first run → onboarding; otherwise a quiet daily update check.
    func start() async {
        channel = await manager.manifest().channel
        lastUpdateCheck = await manager.manifest().lastUpdateCheck
        if location == .managed, !(await manager.missingTools()).isEmpty {
            needsOnboarding = true
            await prepareOnboarding()
            return
        }
        await refresh()
        if location == .managed, autoUpdate { await checkForUpdates(force: false, install: true) }
    }

    /// Latest versions and their download sizes (from the HTTP headers).
    func prepareOnboarding() async {
        do {
            let releases = try await manager.latestReleases()
            let sizes = await manager.downloadSizes(of: releases)
            for release in releases {
                update(release.kind) {
                    $0.version = release.version
                    $0.size = sizes[release.kind]
                }
            }
        } catch {
            installError = "Couldn't reach the download servers. Check your internet connection. (\(error))"
        }
    }

    func refresh() async {
        statuses = await manager.status(location: location)
    }

    // MARK: - Install and update

    func installAll() async {
        await install(ToolKind.allCases)
    }

    func reinstall(_ kind: ToolKind) async {
        await install([kind])
    }

    private func install(_ kinds: [ToolKind]) async {
        guard !isInstalling else { return }
        isInstalling = true
        installError = nil
        for kind in kinds { update(kind) { $0.phase = .waiting } }
        let (events, continuation) = AsyncStream<ToolInstallEvent>.makeStream()
        let consumer = Task { for await event in events { apply(event) } }
        do {
            try await manager.install(kinds) { continuation.yield($0) }
        } catch {
            installError = "\(error)"
        }
        continuation.finish()
        await consumer.value
        isInstalling = false
        await refresh()
        lastUpdateCheck = await manager.manifest().lastUpdateCheck
    }

    func checkForUpdates(force: Bool, install: Bool = false) async {
        guard !isChecking, !isInstalling else { return }
        isChecking = true
        defer { isChecking = false }
        do {
            let updates = try await manager.availableUpdates(force: force)
            lastUpdateCheck = await manager.manifest().lastUpdateCheck
            if updates.isEmpty {
                updateMessage = force ? "Everything is up to date." : nil
                return
            }
            let names = updates.map { "\($0.kind.displayName) \($0.release.version)" }.joined(separator: ", ")
            if install || autoUpdate {
                updateMessage = "Updating \(names)…"
                isChecking = false
                await self.install(updates.map(\.kind))
                updateMessage = installError == nil ? "Updated \(names)." : nil
            } else {
                updateMessage = "Available: \(names)."
            }
        } catch {
            updateMessage = "Couldn't check for updates: \(error)"
        }
    }

    func setChannel(_ channel: UpdateChannel) async {
        do {
            try await manager.setChannel(channel)
            self.channel = channel
            await checkForUpdates(force: true)
        } catch {
            updateMessage = "Couldn't change the channel: \(error)"
        }
    }

    // MARK: - Helpers

    private func apply(_ event: ToolInstallEvent) {
        update(event.kind) { row in
            switch event {
            case .resolving:
                row.phase = .waiting
            case let .downloading(_, received, expected):
                let fraction = expected.flatMap { $0 > 0 ? Double(received) / Double($0) : nil }
                // Re-render at most every 1 %.
                if case let .downloading(old) = row.phase, let old, let fraction, abs(fraction - old) < 0.01, fraction < 1 { return }
                row.phase = .downloading(fraction)
                if let expected, row.size == nil { row.size = expected }
            case .verifying:
                row.phase = .verifying
            case .installing:
                row.phase = .installing
            case let .installed(_, version):
                row.phase = .done(version)
                row.version = version
            case let .failed(_, message):
                row.phase = .failed(message)
            }
        }
    }

    private func update(_ kind: ToolKind, _ change: (inout Row) -> Void) {
        guard let index = rows.firstIndex(where: { $0.kind == kind }) else { return }
        var row = rows[index]
        change(&row)
        if row != rows[index] { rows[index] = row }
    }
}
