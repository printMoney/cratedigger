import CratediggerKit
import SwiftUI

/// The queue: Active, Queued, Not Finished (until dismissed), Finished Today (SPEC §14).
struct QueueListView: View {
    @Environment(AppModel.self) private var app
    let sections: QueueSections
    @Environment(\.appearsActive) private var appearsActive
    @FocusState private var isFocused: Bool
    @State private var selection: Set<DownloadJob.ID> = []

    var body: some View {
        ScrollViewReader { proxy in
            List(selection: $selection) {
                section("Active", sections.active)
                section("Queued", sections.queued)
                section("Not Finished", sections.unfinished, clearing: "Takes these off the list. Files that were downloaded stay in the Library.")
                if !sections.finishedToday.isEmpty {
                    finishedHeader
                    if app.showsFinishedToday { rows(sections.finishedToday) }
                }
            }
            .focused($isFocused)
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .contentMargins(.top, 0, for: .scrollContent)
            .accessibilityLabel("Downloads")
            // Rows added in quick succession kept the list's default height (24) and were cut off:
            // the rows say how tall they are.
            .environment(\.defaultMinListRowHeight, 1)
            .contextMenu(forSelectionType: DownloadJob.ID.self) { ids in
                JobMenu(jobs: jobs(ids))
            } primaryAction: { ids in
                for job in jobs(ids) { app.open(job) }
            }
            .onDeleteCommand { app.askToRemove(selected) }
            .onKeyPress(.space) {
                guard !selected.isEmpty else { return .ignored }
                app.togglePause(selected)
                return .handled
            }
            .focusedSceneValue(\.selectedDownloads, SelectedDownloads(selected))
            .onChange(of: app.highlightedJob, initial: true) { _, id in
                guard let id else { return }
                app.highlightedJob = nil
                selection = [id]
                withAnimation(.snappy) { proxy.scrollTo(id, anchor: .center) }
            }
        }
        .sheet(item: Binding(get: { app.logJob }, set: { app.logJob = $0 })) { job in
            JobLogView(job: job)
        }
    }

    private var selected: [DownloadJob] { jobs(selection) }

    private func jobs(_ ids: Set<DownloadJob.ID>) -> [DownloadJob] {
        sections.all.filter { ids.contains($0.id) }
    }

    @ViewBuilder private func section(_ title: LocalizedStringKey, _ jobs: [DownloadJob], clearing help: LocalizedStringKey? = nil) -> some View {
        if !jobs.isEmpty {
            header {
                Text(title).accessibilityAddTraits(.isHeader)
                Spacer()
                if let help { clearButton(jobs, help) }
            }
            rows(jobs)
        }
    }

    private func rows(_ jobs: [DownloadJob]) -> some View {
        ForEach(jobs) { job in
            let isSelected = selection.contains(job.id)
            JobRow(job: job, isSelected: isSelected, isOnAccent: isSelected && isFocused && appearsActive)
                .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                .alignmentGuide(.listRowSeparatorLeading) { _ in JobRow.textInset }
        }
    }

    /// A plain row: the system's section headers stick to the top, which the controls already occupy.
    private func header(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(content: content)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(height: 26, alignment: .bottom)
            .padding(.bottom, 5)
            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            .listRowSeparator(.hidden, edges: .top)
            .selectionDisabled()
    }

    private var finishedHeader: some View {
        header {
            Button {
                withAnimation(.snappy) { app.showsFinishedToday.toggle() }
            } label: {
                Label("Finished Today (\(sections.finishedToday.count))",
                      systemImage: app.showsFinishedToday ? "chevron.down" : "chevron.right")
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityHint(app.showsFinishedToday ? "Hides the finished downloads" : "Shows the finished downloads")
            Spacer()
            clearButton(sections.finishedToday, "Takes these off the list. The files stay in the Library.")
        }
    }

    private func clearButton(_ jobs: [DownloadJob], _ help: LocalizedStringKey) -> some View {
        Button("Clear") { app.remove(jobs) }
            .buttonStyle(.borderless)
            .font(.callout)
            .help(help)
    }
}

/// What can be done with one or several downloads (context menu and the Download menu).
struct JobMenu: View {
    @Environment(AppModel.self) private var app
    let jobs: [DownloadJob]

    var body: some View {
        let pausable = jobs.filter(\.canPause), paused = jobs.filter { $0.state == .paused }, retriable = jobs.filter(\.canRetry)
        if jobs.count == 1, let job = jobs.first {
            if !job.finished.isEmpty { Button("Open") { app.open(job) } }
            Button("Show in Finder") { app.reveal(job) }
            Divider()
        }
        if !pausable.isEmpty { Button("Pause") { pausable.forEach(app.pause) } }
        if !paused.isEmpty { Button("Resume") { paused.forEach(app.resume) } }
        if !retriable.isEmpty { Button(retriable.count == 1 ? retriable[0].retryTitle : localized("Retry")) { retriable.forEach(app.retry) } }
        let active = jobs.filter { !$0.state.isFinished }
        if !active.isEmpty { Button("Cancel") { active.forEach(app.cancel) } }
        if !pausable.isEmpty || !paused.isEmpty || !retriable.isEmpty || !active.isEmpty { Divider() }
        Button(jobs.count == 1 ? "Copy Link" : "Copy Links") { app.copy(jobs.map(\.request.url.absoluteString).joined(separator: "\n")) }
        if jobs.count == 1, let job = jobs.first {
            Button("Copy Command") { app.copyCommand(for: job) }
            Button("Show Log") { app.showLog(job) }
        }
        Divider()
        Button(active.isEmpty ? "Remove from List" : "Cancel and Remove", role: .destructive) { app.remove(jobs) }
    }
}

struct JobRow: View {
    /// Picture plus padding; a little more while there is a progress bar.
    static let minimumHeight: CGFloat = 60
    private nonisolated static let picture: CGFloat = 44
    private nonisolated static let spacing: CGFloat = 12
    /// Where the text starts (the separators start there, too).
    nonisolated static let textInset = picture + spacing
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    let job: DownloadJob
    var isSelected = false
    /// Selected in the list that has the keyboard: it lies on the accent colour.
    var isOnAccent = false
    @State private var hovering = false
    @State private var showsFailures = false

    var body: some View {
        HStack(spacing: Self.spacing) {
            Thumbnail(url: job.thumbnailURL, height: Self.picture, symbol: job.isMusic ? "music.note" : "film")
            VStack(alignment: .leading, spacing: 3) {
                Text(job.title)
                    .lineLimit(1)
                    .font(.body.weight(.medium))
                Text(job.statusLine)
                    .font(.callout)
                    .foregroundStyle(isOnAccent ? AnyShapeStyle(.white) : job.state == .failed ? AnyShapeStyle(.caution) : AnyShapeStyle(.secondary))
                    .lineLimit(job.state == .failed ? 2 : 1)
                    .monospacedDigit()
                if job.state.isRunning || job.state == .paused {
                    ProgressView(value: job.overallFraction ?? 0)
                        .progressViewStyle(.linear)
                        .controlSize(.small)
                        .opacity(job.overallFraction == nil ? 0.4 : 1)
                        .tint(isOnAccent ? .white : nil)
                        .accessibilityHidden(true)
                }
            }
            Spacer(minLength: 8)
            help.environment(\.colorScheme, isOnAccent ? .dark : colorScheme)
            // Both always take their space, so nothing moves when the pointer comes.
            ZStack(alignment: .trailing) {
                StatusChip(state: job.state).opacity(showsActions ? 0 : 1)
                actions.opacity(showsActions ? 1 : 0)
            }
        }
        .padding(.vertical, 6)
        .frame(minHeight: Self.minimumHeight)
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(job.title)
        .accessibilityValue(spokenStatus)
        .accessibilityActions { accessibilityActions }
    }

    private var showsActions: Bool { hovering || isSelected }

    private var spokenStatus: String {
        guard job.state.isRunning || job.state == .paused, let fraction = job.overallFraction else { return job.statusLine }
        return "\(job.statusLine), \(Format.percent(fraction))"
    }

    /// What to do about a problem: the error's own button, the failed items, an unplayable file.
    @ViewBuilder private var help: some View {
        Group {
            if !job.failures.isEmpty {
                Button(job.failures.count == 1 ? "1 Problem" : "\(job.failures.count) Problems") { showsFailures = true }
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
        HStack(spacing: 2) {
            if job.canPause { iconButton("pause.fill", Text("Pause")) { app.pause(job) } }
            if job.state == .paused { iconButton("play.fill", Text("Resume")) { app.resume(job) } }
            if job.canRetry { iconButton("arrow.clockwise", Text(verbatim: job.retryTitle)) { app.retry(job) } }
            if !job.state.isFinished { iconButton("xmark", Text("Cancel")) { app.cancel(job) } }
            iconButton("magnifyingglass", Text("Show in Finder")) { app.reveal(job) }
        }
        .frame(minWidth: 84, alignment: .trailing)
    }

    /// Everything the pointer finds in the row, for VoiceOver.
    @ViewBuilder private var accessibilityActions: some View {
        if job.canPause { Button("Pause") { app.pause(job) } }
        if job.state == .paused { Button("Resume") { app.resume(job) } }
        if job.canRetry { Button(job.retryTitle) { app.retry(job) } }
        if !job.state.isFinished { Button("Cancel") { app.cancel(job) } }
        Button("Show in Finder") { app.reveal(job) }
        Button("Show Log") { app.showLog(job) }
    }

    private func iconButton(_ symbol: String, _ title: Text, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 24, height: 24).contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .help(title)
        .accessibilityLabel(title)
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

/// What the Download menu needs to know about the selected downloads. It changes rarely, so
/// menus aren't rebuilt with every progress update.
struct SelectedDownloads: Equatable {
    var ids: Set<DownloadJob.ID>
    var canPause: Bool
    var canResume: Bool
    var canRetry: Bool
    var isActive: Bool

    init(_ jobs: [DownloadJob]) {
        ids = Set(jobs.map(\.id))
        canPause = jobs.contains(where: \.canPause)
        canResume = jobs.contains { $0.state == .paused }
        canRetry = jobs.contains(where: \.canRetry)
        isActive = jobs.contains { !$0.state.isFinished }
    }
}
