import AppKit
import CratediggerKit
import SwiftUI

/// The menu bar's menus: everything the window offers, by keyboard (SPEC §14).
struct AppCommands: Commands {
    let app: AppModel
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.selectedDownloads) private var selected
    @FocusedValue(\.selectedFiles) private var files

    var body: some Commands {
        let _ = remember()
        CommandGroup(replacing: .appInfo) {
            Button("About \(AppInfo.name)") { AboutPanel.show() }
        }
        CommandGroup(replacing: .newItem) {
            Button("Enter Link") { app.focusField() }
                .keyboardShortcut("l")
            Button("Download Link in Clipboard") { app.downloadClipboard() }
                .keyboardShortcut("v", modifiers: [.command, .option])
                .disabled(!app.readyToDownload)
        }
        CommandGroup(after: .textEditing) {
            Button("Find in Library") { app.findInLibrary() }
                .keyboardShortcut("f")
        }
        SidebarCommands()
        CommandGroup(before: .sidebar) {
            ForEach(Array(SidebarItem.allCases.enumerated()), id: \.element) { index, item in
                Button(item.title) {
                    app.selection = item
                    app.showMainWindow()
                }
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
            Divider()
        }
        CommandMenu("Download") {
            Button("Pause") { jobs.filter(\.canPause).forEach(app.pause) }
                .keyboardShortcut("p", modifiers: [.command, .option])
                .disabled(selected?.canPause != true)
            Button("Resume") { jobs.filter { $0.state == .paused }.forEach(app.resume) }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(selected?.canResume != true)
            Button("Retry") { jobs.filter(\.canRetry).forEach(app.retry) }
                .keyboardShortcut("r")
                .disabled(selected?.canRetry != true)
            Button("Cancel") { jobs.filter { !$0.state.isFinished }.forEach(app.cancel) }
                .keyboardShortcut(".")
                .disabled(selected?.isActive != true)
            Divider()
            Button("Show in Finder") { reveal() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(isNothingSelected)
            Button("Copy Link") { copyLinks() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(selected?.ids.isEmpty != false)
            Button("Show Log") { if let job = jobs.first { app.showLog(job) } }
                .keyboardShortcut("l", modifiers: [.command, .option])
                .disabled(selected?.ids.count != 1)
            Divider()
            Button("Pause All") { app.pauseAll() }
                .disabled(app.summary.active == 0)
            Button("Resume All") { app.resumeAll() }
                .disabled(app.summary.paused == 0)
        }
        CommandGroup(replacing: .help) {
            Link("Supported Sites", destination: AboutPanel.supportedSites)
        }
    }

    private var jobs: [DownloadJob] { app.jobs.filter { selected?.ids.contains($0.id) == true } }
    private var isNothingSelected: Bool { selected?.ids.isEmpty != false && files?.isEmpty != false }

    private func reveal() {
        if let files, !files.isEmpty { app.reveal(files: files) } else { jobs.forEach(app.reveal) }
    }

    private func copyLinks() {
        app.copy(jobs.map(\.request.url.absoluteString).joined(separator: "\n"))
    }

    /// Reopening the main window needs SwiftUI's `openWindow`, also when no window is left.
    private func remember() {
        let openWindow = openWindow
        app.openMainWindow = { openWindow(id: "main") }
    }
}

/// The standard About window, with credits for the tools that do the work.
enum AboutPanel {
    static let supportedSites = URL(string: "https://github.com/yt-dlp/yt-dlp/blob/master/supportedsites.md")!

    static func show() {
        let credits = NSMutableAttributedString()
        func add(_ text: String, link: String? = nil) {
            var attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.labelColor]
            if let link { attributes[.link] = URL(string: link) }
            credits.append(NSAttributedString(string: text, attributes: attributes))
        }
        add("Downloads with ")
        add("yt-dlp", link: "https://github.com/yt-dlp/yt-dlp")
        add(", converts with ")
        add("FFmpeg", link: "https://ffmpeg.org")
        add(", solves YouTube's puzzles with ")
        add("Deno", link: "https://deno.com")
        add(".")
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        credits.addAttribute(.paragraphStyle, value: centered, range: NSRange(location: 0, length: credits.length))
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }
}

extension FocusedValues {
    /// The downloads selected in the queue.
    @Entry var selectedDownloads: SelectedDownloads?
    /// The files selected in the Library.
    @Entry var selectedFiles: [URL]?
}
