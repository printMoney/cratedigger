import AppKit
import CratediggerKit
import UserNotifications

/// Notifications about finished and failed downloads, with Show in Finder and Retry (SPEC §14).
/// Permission is asked for after the first finished download, never at launch.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    weak var app: AppModel?
    /// Test homes stay silent.
    private let enabled = (ProcessInfo.processInfo.environment["CRATEDIGGER_HOME"] ?? "").isEmpty || DemoOptions.notifications

    private nonisolated enum Category {
        static let finished = "finished"
        static let failed = "failed"
        static let info = "info"
    }

    private nonisolated enum Action {
        static let reveal = "reveal"
        static let retry = "retry"
    }

    func start() {
        guard enabled else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Category.finished, actions: [UNNotificationAction(identifier: Action.reveal, title: localized("Show in Finder"), options: [.foreground])], intentIdentifiers: []),
            UNNotificationCategory(identifier: Category.failed, actions: [UNNotificationAction(identifier: Action.retry, title: localized("Retry"))], intentIdentifiers: []),
            UNNotificationCategory(identifier: Category.info, actions: [], intentIdentifiers: []),
        ])
    }

    func post(_ notice: DownloadNotice) {
        guard enabled, let settings = app?.settings, notice.kind == .finished ? settings.notifyFinished : settings.notifyFailed else { return }
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.body = notice.body
        content.categoryIdentifier = notice.kind == .finished ? Category.finished : Category.failed
        content.threadIdentifier = notice.kind.rawValue // grouped: finished together, failed together
        content.userInfo = ["job": notice.jobID.uuidString]
        if notice.kind == .failed { content.sound = .default }
        send(content, id: "\(notice.kind.rawValue)-\(notice.jobID.uuidString)", mayAsk: notice.kind == .finished)
    }

    /// The hotkey's answer ("Download added"). Without notifications a sound says how it went,
    /// and the menu bar panel has the words.
    func tell(_ answer: QuickAnswer) {
        guard enabled else { return }
        let content = UNMutableNotificationContent()
        content.title = answer.title
        content.body = answer.body
        content.categoryIdentifier = Category.info
        content.threadIdentifier = Category.info
        Task {
            if await !send(content, id: "info-\(UUID().uuidString)", mayAsk: false) {
                NSSound(named: answer.isProblem ? "Basso" : "Pop")?.play()
            }
        }
    }

    private func send(_ content: UNMutableNotificationContent, id: String, mayAsk: Bool) {
        Task { _ = await send(content, id: id, mayAsk: mayAsk) }
    }

    /// false: there is no permission for notifications.
    private func send(_ content: UNMutableNotificationContent, id: String, mayAsk: Bool) async -> Bool {
        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined:
            guard mayAsk, (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return false }
        case .denied:
            return false
        default:
            break
        }
        try? await center.add(request)
        return true
    }

    // MARK: - Delegate (called by the system, possibly off the main thread)

    /// With the window in front the queue already shows it.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        let isInfo = notification.request.content.categoryIdentifier == Category.info
        let windowInFront = await MainActor.run { NSApp.isActive && NSApp.keyWindow?.isMainDownloadsWindow == true }
        return windowInFront && !isInfo ? [.list] : [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let action = response.actionIdentifier
        let job = (response.notification.request.content.userInfo["job"] as? String).flatMap(UUID.init(uuidString:))
        await handle(action, job: job)
    }

    private func handle(_ action: String, job id: UUID?) async {
        guard let app else { return }
        // Clicking a notification may have started the app: the list comes first.
        for _ in 0..<100 where !app.listLoaded { try? await Task.sleep(for: .milliseconds(100)) }
        let job = app.jobs.first { $0.id == id }
        switch action {
        case Action.reveal:
            if let job { app.reveal(job) }
        case Action.retry:
            // An old notification: it may have been retried or finished since.
            if let job, job.canRetry { app.retry(job) }
        default:
            app.selection = .downloads
            app.highlightedJob = id
            app.showMainWindow()
        }
    }
}

extension NSWindow {
    /// SwiftUI's `Window(id: "main")`.
    var isMainDownloadsWindow: Bool { identifier?.rawValue.hasPrefix("main") == true }
}
