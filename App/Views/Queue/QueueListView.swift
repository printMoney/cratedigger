import CratediggerKit
import SwiftUI

/// The queue: Active, Queued, Not Finished (until dismissed), Finished Today (SPEC §14).
struct QueueListView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let listed = app.jobs.filter { $0.hiddenFromQueue != true }
        let active = listed.filter { $0.state.isRunning || $0.state == .paused || ($0.state == .queued && $0.resumeAt != nil) }
        let queued = listed.filter { $0.state == .queued && $0.resumeAt == nil }
        let unfinished = newestFirst(listed.filter(\.needsAttention))
        let today = newestFirst(listed.filter { $0.state == .done && !$0.needsAttention && Calendar.current.isDateInToday($0.finishedAt ?? $0.createdAt) })
        ScrollViewReader { proxy in
            List {
                if !active.isEmpty { section("Active", active) }
                if !queued.isEmpty { section("Queued", queued) }
                if !unfinished.isEmpty {
                    Section {
                        rows(unfinished)
                    } header: {
                        HStack {
                            Text("Not Finished")
                            Spacer()
                            clearButton(unfinished, "Takes these off the list. Files that were downloaded stay in the Library.")
                        }
                    }
                }
                if !today.isEmpty {
                    Section {
                        if app.showsFinishedToday { rows(today) }
                    } header: {
                        HStack {
                            Button {
                                withAnimation(.snappy) { app.showsFinishedToday.toggle() }
                            } label: {
                                Label("Finished Today (\(today.count.formatted()))", systemImage: app.showsFinishedToday ? "chevron.down" : "chevron.right")
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint(app.showsFinishedToday ? "Hides the finished downloads" : "Shows the finished downloads")
                            Spacer()
                            clearButton(today, "Takes these off the list. The files stay in the Library.")
                        }
                    }
                }
                if active.isEmpty && queued.isEmpty && unfinished.isEmpty && today.isEmpty {
                    Text("Nothing downloading. Earlier downloads are in the Library.")
                        .foregroundStyle(.secondary)
                }
            }
            .listStyle(.inset)
            // Rows added in quick succession kept the list's default height (24) and were cut off.
            .environment(\.defaultMinListRowHeight, JobRow.minimumHeight)
            .onChange(of: app.highlightedJob) { _, id in
                guard let id else { return }
                withAnimation(.snappy) { proxy.scrollTo(id, anchor: .center) }
            }
        }
        .sheet(item: Binding(get: { app.logJob }, set: { app.logJob = $0 })) { job in
            JobLogView(job: job)
        }
    }

    private func newestFirst(_ jobs: [DownloadJob]) -> [DownloadJob] {
        jobs.sorted { ($0.finishedAt ?? $0.createdAt) > ($1.finishedAt ?? $1.createdAt) }
    }

    private func section(_ title: String, _ jobs: [DownloadJob]) -> some View {
        Section(title) { rows(jobs) }
    }

    private func rows(_ jobs: [DownloadJob]) -> some View {
        ForEach(jobs) { job in
            JobRow(job: job, highlighted: app.highlightedJob == job.id)
                .id(job.id)
        }
    }

    private func clearButton(_ jobs: [DownloadJob], _ help: String) -> some View {
        Button("Clear") { app.remove(jobs) }
            .buttonStyle(.borderless)
            .font(.callout)
            .help(help)
    }
}

struct JobRow: View {
    /// Picture plus padding; a little more while there is a progress bar.
    static let minimumHeight: CGFloat = 60
    @Environment(AppModel.self) private var app
    let job: DownloadJob
    var highlighted = false
    @State private var hovering = false
    @State private var showsFailures = false

    var body: some View {
        HStack(spacing: 12) {
            Thumbnail(url: job.thumbnailURL, square: job.isMusic, height: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(job.title)
                    .lineLimit(1)
                    .font(.body.weight(.medium))
                Text(job.statusLine)
                    .font(.callout)
                    .foregroundStyle(job.state == .failed ? .orange : .secondary)
                    .lineLimit(job.state == .failed ? 2 : 1)
                    .monospacedDigit()
                if job.state.isRunning || job.state == .paused {
                    ProgressView(value: job.overallFraction ?? 0)
                        .progressViewStyle(.linear)
                        .controlSize(.small)
                        .opacity(job.overallFraction == nil ? 0.4 : 1)
                }
            }
            Spacer(minLength: 8)
            help
            if hovering { actions } else { StatusChip(state: job.state) }
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .listRowBackground(highlighted ? Color.accentColor.opacity(0.12) : nil)
        .contextMenu { menu }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(job.title), \(job.statusLine)")
    }

    /// What to do about a problem: the error's own button, the failed items, an unplayable file.
    @ViewBuilder private var help: some View {
        Group {
            if !job.failures.isEmpty {
                Button(job.failures.count == 1 ? "1 Problem" : "\(job.failures.count.formatted()) Problems") { showsFailures = true }
                    .popover(isPresented: $showsFailures, arrowEdge: .bottom) { FailureList(job: job) }
                    .help("Which items didn't work, and why")
            }
            if let diagnosis = job.diagnosis, job.state == .failed || (job.state == .done && diagnosis.action != .copyLog) {
                ErrorActionButton(diagnosis: diagnosis, job: job)
            }
            if job.state == .done, job.finished.contains(where: { $0.playable == false }) {
                Button("Get the Original") { app.downloadOriginal(of: job) }
                    .help("QuickTime can't play this file. Downloads the original stream next to it.")
            }
        }
        .controlSize(.small)
        .fixedSize()
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 4) {
            if job.state.isRunning || job.state == .queued {
                iconButton("pause.fill", "Pause") { app.pause(job) }
            }
            if job.state == .paused {
                iconButton("play.fill", "Resume") { app.resume(job) }
            }
            if job.canRetry {
                iconButton("arrow.clockwise", job.retryTitle) { app.retry(job) }
            }
            if !job.state.isFinished {
                iconButton("xmark", "Cancel") { app.cancel(job) }
            }
            iconButton("magnifyingglass", "Show in Finder") { app.reveal(job) }
        }
    }

    private func iconButton(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 22, height: 22)
        }
        .buttonStyle(.borderless)
        .help(title)
        .accessibilityLabel(title)
    }

    @ViewBuilder private var menu: some View {
        Button("Copy Link") { app.copy(job.request.url.absoluteString) }
        Button("Copy Command") { app.copyCommand(for: job) }
        Button("Show Log") { app.showLog(job) }
        Divider()
        if job.canRetry { Button(job.retryTitle) { app.retry(job) } }
        Button("Open Folder") { NSWorkspace.shared.open(URL(filePath: job.request.destinationFolder)) }
        Divider()
        Button(job.state.isFinished ? "Remove from List" : "Cancel and Remove", role: .destructive) { app.remove([job]) }
    }
}

/// Items of a list that didn't work, each with its reason (SPEC §11).
private struct FailureList: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let job: DownloadJob

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            List(Array(job.failures.enumerated()), id: \.offset) { _, failure in
                VStack(alignment: .leading, spacing: 2) {
                    Text(failure.itemID ?? failure.diagnosis.title).font(.callout.weight(.medium))
                    Text(failure.diagnosis.message).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            HStack {
                Spacer()
                if job.canRetry {
                    Button(job.retryTitle) {
                        app.retry(job)
                        dismiss()
                    }
                }
            }
            .padding(10)
        }
        .frame(width: 420, height: 260)
    }
}

/// The last 500 lines of yt-dlp's output, with Copy Log.
struct JobLogView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let job: DownloadJob
    @State private var text = ""

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                Text(text)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            HStack {
                Text(job.title).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button("Copy Log") { app.copy(text) }
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 720, height: 460)
        .task { text = await app.log(for: job) }
    }
}
