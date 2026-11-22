import CratediggerKit
import SwiftUI

/// The queue: Active, Queued, Finished today (SPEC §14).
struct QueueListView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let active = app.jobs.filter { $0.state.isRunning || $0.state == .paused || ($0.state == .queued && $0.resumeAt != nil) }
        let queued = app.jobs.filter { $0.state == .queued && $0.resumeAt == nil }
        let today = app.jobs.filter { $0.state.isFinished && Calendar.current.isDateInToday($0.finishedAt ?? $0.createdAt) }
            .sorted { ($0.finishedAt ?? $0.createdAt) > ($1.finishedAt ?? $1.createdAt) }
        ScrollViewReader { proxy in
            List {
                if !active.isEmpty { section("Active", active) }
                if !queued.isEmpty { section("Queued", queued) }
                if !today.isEmpty { section("Finished Today", today) }
                if active.isEmpty && queued.isEmpty && today.isEmpty {
                    Text("Nothing downloading. Earlier downloads are in the Library.")
                        .foregroundStyle(.secondary)
                }
            }
            .listStyle(.inset)
            .onChange(of: app.highlightedJob) { _, id in
                guard let id else { return }
                withAnimation(.snappy) { proxy.scrollTo(id, anchor: .center) }
            }
        }
        .sheet(item: Binding(get: { app.logJob }, set: { app.logJob = $0 })) { job in
            JobLogView(job: job)
        }
    }

    private func section(_ title: String, _ jobs: [DownloadJob]) -> some View {
        Section(title) {
            ForEach(jobs) { job in
                JobRow(job: job, highlighted: app.highlightedJob == job.id)
                    .id(job.id)
            }
        }
    }
}

struct JobRow: View {
    @Environment(AppModel.self) private var app
    let job: DownloadJob
    var highlighted = false
    @State private var hovering = false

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
                    .lineLimit(1)
                    .monospacedDigit()
                if job.state.isRunning || job.state == .paused {
                    ProgressView(value: job.overallFraction ?? 0)
                        .progressViewStyle(.linear)
                        .controlSize(.small)
                        .opacity(job.overallFraction == nil ? 0.4 : 1)
                }
            }
            Spacer(minLength: 8)
            if hovering { actions } else { StatusChip(state: job.state) }
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .listRowBackground(highlighted ? Color.accentColor.opacity(0.12) : nil)
        .contextMenu { menu }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(job.title), \(job.statusLine)")
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 4) {
            if job.state.isRunning || job.state == .queued {
                iconButton("pause.fill", "Pause") { app.pause(job) }
            }
            if job.state == .paused {
                iconButton("play.fill", "Resume") { app.resume(job) }
            }
            if job.state == .failed {
                iconButton("arrow.clockwise", "Retry") { app.retry(job) }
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
        Button("Copy Command") { app.copy(app.commandLine(for: job)) }
        Button("Show Log") { app.showLog(job) }
        Divider()
        if job.state == .failed || (job.state == .done && !job.failures.isEmpty) {
            Button("Retry Failed Items") { app.retry(job) }
        }
        Button("Open Folder") { NSWorkspace.shared.open(URL(filePath: job.request.destinationFolder)) }
        Divider()
        Button(job.state.isFinished ? "Remove from List" : "Cancel and Remove", role: .destructive) { app.remove(job) }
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
