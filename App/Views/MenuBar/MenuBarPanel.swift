import AppKit
import CratediggerKit
import SwiftUI

/// The menu bar panel: clipboard card, active downloads, bottom row (SPEC §14).
struct MenuBarPanel: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let working = app.jobs.filter { $0.hiddenFromQueue != true && ($0.state.isRunning || $0.state == .paused) }
        VStack(alignment: .leading, spacing: 12) {
            ClipboardCard()
            if app.interruptedCount > 0 { ResumeOffer() }
            if !working.isEmpty {
                VStack(spacing: 8) {
                    ForEach(working.prefix(5)) { MiniJobRow(job: $0) }
                }
            }
            if let rest = restText(working.count) {
                Text(rest).font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            HStack(spacing: 14) {
                Button("Open \(AppInfo.name)") { app.showMainWindow() }
                Spacer()
                if app.summary.active > 0 {
                    icon("pause.fill", Text("Pause All")) { app.pauseAll() }
                } else if app.summary.paused > 0 {
                    icon("play.fill", Text("Resume All")) { app.resumeAll() }
                }
                icon("gearshape", Text("Settings…")) {
                    NSApp.activate()
                    openSettings()
                }
                icon("power", Text("Quit \(AppInfo.name)")) { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
        }
        .padding(14)
        .frame(width: 360)
    }

    private func restText(_ shown: Int) -> String? {
        var parts: [String] = []
        if shown > 5 { parts.append(localized("\(shown - 5) more")) }
        if app.summary.queued > 0 { parts.append(localized("\(app.summary.queued) queued")) }
        if parts.isEmpty, shown == 0, app.summary.active == 0 { return localized("Nothing is downloading.") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func icon(_ symbol: String, _ title: Text, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 20, height: 20) }
            .help(title)
            .accessibilityLabel(title)
    }
}

/// "Link in the clipboard → Download as M4A ▾", or a small paste field. Only the *kind* of
/// content is detected; nothing is read until you click.
private struct ClipboardCard: View {
    @Environment(AppModel.self) private var app
    @Environment(ToolsModel.self) private var tools
    @Environment(AppSettings.self) private var settings
    @State private var hasLink = DemoOptions.clipboardLink
    @State private var seenChange = -1
    @State private var typed = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if app.quickAdds > 0 {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(app.quickAdds == 1 ? "Looking at the link…" : "Looking at \(app.quickAdds) links…").foregroundStyle(.secondary)
                }
            } else if let answer = app.quickAnswer {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(answer.title).font(.callout.weight(.medium))
                        if !answer.body.isEmpty { Text(answer.body).font(.caption).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: answer.isProblem ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(answer.isProblem ? .orange : .green)
                }
                .accessibilityElement(children: .combine)
            }
            if hasLink {
                Label("Link in the clipboard", systemImage: "link").font(.headline)
                HStack(spacing: 8) {
                    Menu("Download as \(settings.quickFormat.shortName)") {
                        ForEach(OutputFormat.allCases, id: \.self) { format in
                            Button(format.displayName) {
                                settings.quickFormat = format
                                app.downloadClipboard(as: format)
                            }
                        }
                    } primaryAction: {
                        app.downloadClipboard(as: settings.quickFormat)
                    }
                    .fixedSize()
                    .disabled(!app.readyToDownload)
                    .accessibilityLabel("Download the link in the clipboard as \(settings.quickFormat.shortName)")
                    Spacer()
                }
            } else {
                HStack(spacing: 8) {
                    TextField("Paste a link", text: $typed)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(addTyped)
                    Button("Add", action: addTyped).disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty || !app.readyToDownload)
                }
            }
            if !app.readyToDownload {
                HStack {
                    Text(tools.isInstalling ? "Installing the helper tools…" : tools.toolsMissing ? "The helper tools aren't installed yet." : "The helper tools don't work.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if tools.toolsMissing, !tools.isInstalling {
                        Button("Install…") {
                            app.selection = .downloads
                            app.showMainWindow()
                            tools.offerOnboarding()
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
        .task {
            while !Task.isCancelled {
                await look()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func look() async {
        let pasteboard = NSPasteboard.general
        guard pasteboard.changeCount != seenChange, !DemoOptions.clipboardLink else { return }
        seenChange = pasteboard.changeCount
        let found = try? await pasteboard.detectedPatterns(for: [\.probableWebURL, \.links])
        hasLink = found?.isEmpty == false
    }

    private func addTyped() {
        let text = typed
        typed = ""
        app.quickAdd(text, format: settings.quickFormat)
    }
}

/// "2 downloads didn't finish last time."
private struct ResumeOffer: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack {
            Text(app.interruptedCount == 1 ? "1 download didn't finish last time." : "\(app.interruptedCount) downloads didn't finish last time.").font(.callout)
            Spacer()
            Button("Resume") { app.resumeInterrupted() }
            Button("Not Now") { app.dismissInterrupted() }
        }
        .controlSize(.small)
    }
}

private struct MiniJobRow: View {
    @Environment(AppModel.self) private var app
    let job: DownloadJob

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(job.title).font(.callout.weight(.medium)).lineLimit(1)
                ProgressView(value: job.overallFraction ?? 0).progressViewStyle(.linear).controlSize(.mini).accessibilityHidden(true)
                Text(job.statusLine).font(.caption).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
            }
            if job.state == .paused {
                button("play.fill", Text("Resume")) { app.resume(job) }
            } else {
                button("pause.fill", Text("Pause")) { app.pause(job) }
            }
            button("xmark", Text("Cancel")) { app.cancel(job) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(job.title), \(job.statusLine)")
    }

    private func button(_ symbol: String, _ title: Text, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 18, height: 18) }
            .buttonStyle(.borderless)
            .help(title)
            .accessibilityLabel(title)
    }
}
