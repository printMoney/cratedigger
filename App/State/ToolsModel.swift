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
    /// Last install or update failure, shown in onboarding and Settings ▸ Tools.
    private(set) var installError: String?
    private(set) var updateMessage: String?
    private(set) var lastUpdateCheck: Date?
    /// Found by the daily check while "Update automatically" is off.
    private(set) var pendingUpdates: [ToolUpdate] = []
    /// The app's own tools aren't all installed (a fact, whatever is on screen).
    private(set) var toolsMissing = false
    /// The welcome sheet is open. Closing the window closes it; it comes back with the window.
    var showsOnboarding = false
    private var launched = false
    /// The last update check couldn't reach every tool's server: don't mark it done.
    private var lastCheckHadFailures = false

    var location: ToolLocation {
        didSet {
            UserDefaults.app.set(location.rawValue, forKey: "toolLocation")
            Task { await refresh() }
        }
    }

    var autoUpdate: Bool {
        didSet { UserDefaults.app.set(autoUpdate, forKey: "autoUpdateTools") }
    }

    /// Settings ▸ Advanced ▸ Reset: Cratedigger's own tools, stable versions, updated automatically.
    func resetPreferences() {
        if location != .managed { location = .managed }
        autoUpdate = true
        guard channel != .stable else { return }
        channel = .stable
        Task { try? await manager.setChannel(.stable) }
    }

    private(set) var channel: UpdateChannel = .stable

    init(manager: ToolManager = ToolManager()) {
        self.manager = manager
        location = ToolLocation(rawValue: UserDefaults.app.string(forKey: "toolLocation") ?? "") ?? .managed
        autoUpdate = UserDefaults.app.object(forKey: "autoUpdateTools") as? Bool ?? true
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

    /// Called when the main window appears. The work runs in a task the model owns:
    /// closing the window must not cancel an install or update halfway.
    func launch() {
        guard !launched else { return }
        launched = true
        Task {
            await start()
            if DemoOptions.autoInstall, toolsMissing { await installMissing() }
        }
    }

    /// First run → onboarding; otherwise the daily update check.
    func start() async {
        // Nothing downloads yet at launch, so older yt-dlp versions can go.
        await manager.removeUnusedVersions()
        channel = await manager.manifest().channel
        lastUpdateCheck = await manager.manifest().lastUpdateCheck
        await refresh()
        if toolsMissing {
            showsOnboarding = true
            await prepareOnboarding()
            return
        }
        if location == .managed { await checkForUpdates(force: false) }
    }

    /// Latest versions and their download sizes (from the HTTP headers).
    func prepareOnboarding() async {
        do {
            if !isInstalling { installError = nil }
            let releases = try await manager.latestReleases()
            let sizes = await manager.downloadSizes(of: releases)
            for release in releases {
                update(release.kind) {
                    $0.version = release.version
                    $0.size = sizes[release.kind]
                }
            }
        } catch {
            installError = localized("Couldn't reach the download servers. Check your internet connection. (\("\(error)"))")
        }
    }

    func refresh() async {
        statuses = await manager.status(location: location)
        let missing = location == .managed ? await manager.missingTools() : []
        toolsMissing = !missing.isEmpty
    }

    /// Whenever the main window opens (or the menu bar asks): without tools nothing works.
    func offerOnboarding() {
        guard toolsMissing else { return }
        showsOnboarding = true
        if !isInstalling, totalDownloadSize == nil { Task { await prepareOnboarding() } }
    }

    // MARK: - Install and update

    /// Onboarding's Install / Try Again: only what is missing (or failed last time).
    func installMissing() async {
        let missing = await manager.missingTools()
        await install(missing.isEmpty ? ToolKind.allCases : missing)
    }

    /// Settings ▸ Tools ▸ Reinstall.
    func reinstallAll() async {
        await install(ToolKind.allCases)
    }

    func installPendingUpdates() async {
        let kinds = pendingUpdates.map(\.kind)
        guard !kinds.isEmpty else { return }
        updateMessage = localized("Updating \(names(pendingUpdates))…")
        await install(kinds)
        if installError == nil {
            updateMessage = localized("Updated \(names(pendingUpdates)).")
            pendingUpdates = []
            if !lastCheckHadFailures { try? await manager.recordUpdateCheck() }
            lastUpdateCheck = await manager.manifest().lastUpdateCheck
        } else {
            updateMessage = nil
        }
    }

    enum UpdateOutcome { case updated, nothingNewer, homebrew, failed(String) }

    /// What using the Homebrew tools means right now (their yt-dlp is often older).
    func homebrewAdvice() async -> String {
        let installed = await manager.status(location: .homebrew).first { $0.kind == .ytDlp }?.version
        return HomebrewAdvice.message(installed: installed, latest: rows.first { $0.kind == .ytDlp }?.version)
    }

    /// Back to Cratedigger's own tools; offers to install them when they are missing.
    func useOwnTools() async {
        if location != .managed { location = .managed }
        await refresh()
        offerOnboarding()
    }

    /// "Update yt-dlp" next to an error: look now and install what is newer.
    func updateNow() async -> UpdateOutcome {
        guard location == .managed else { return .homebrew }
        await whatIsUnderWay()
        let before = statuses.map(\.version)
        await checkForUpdates(force: true)
        if !pendingUpdates.isEmpty { await installPendingUpdates() }
        if let installError { return .failed(installError) }
        if statuses.map(\.version) != before { return .updated }
        return lastCheckHadFailures ? .failed(updateMessage ?? localized("The download servers couldn't be reached.")) : .nothingNewer
    }

    /// Reinstalls some tools. false: it didn't work (a message says why).
    func reinstall(_ kinds: [ToolKind]) async -> Bool {
        await whatIsUnderWay()
        await install(kinds)
        return installError == nil
    }

    /// A check or install that is already running ends first.
    private func whatIsUnderWay() async {
        while isChecking || isInstalling { try? await Task.sleep(for: .milliseconds(200)) }
    }

    private func install(_ kinds: [ToolKind]) async {
        guard !isInstalling, !kinds.isEmpty else { return }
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
    }

    /// The daily check (SPEC §12): always looks, installs right away when "Update
    /// automatically" is on, otherwise offers "Install Updates". The check is recorded
    /// only when nothing is left to do, so a failed update is retried next launch.
    func checkForUpdates(force: Bool) async {
        guard !isChecking, !isInstalling else { return }
        isChecking = true
        let check = await manager.checkForUpdates(force: force)
        isChecking = false
        guard check.performed else { return }
        lastCheckHadFailures = !check.failures.isEmpty
        let problems = check.failures.sorted { $0.key.rawValue < $1.key.rawValue }
            .map { "\($0.key.displayName): \($0.value)" }.joined(separator: "\n")
        pendingUpdates = check.updates
        if check.updates.isEmpty {
            if problems.isEmpty {
                try? await manager.recordUpdateCheck()
                updateMessage = force ? localized("Everything is up to date.") : nil
            } else {
                updateMessage = localized("Couldn't check every tool:") + "\n" + problems
            }
        } else if autoUpdate {
            await installPendingUpdates()
        } else {
            updateMessage = localized("Update available: \(names(check.updates)).")
            if problems.isEmpty { try? await manager.recordUpdateCheck() }
        }
        lastUpdateCheck = await manager.manifest().lastUpdateCheck
    }

    func setChannel(_ channel: UpdateChannel) async {
        do {
            try await manager.setChannel(channel)
            self.channel = channel
            await checkForUpdates(force: true)
        } catch {
            updateMessage = localized("Couldn't change the channel: \("\(error)")")
        }
    }

    // MARK: - Helpers

    private func names(_ updates: [ToolUpdate]) -> String {
        updates.map { "\($0.kind.displayName) \($0.release.version)" }.joined(separator: ", ")
    }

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
