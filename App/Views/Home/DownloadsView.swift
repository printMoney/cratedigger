import AppKit
import CratediggerKit
import SwiftUI

/// Downloads: hero smart field, detection card, action cluster, queue (SPEC §14).
struct DownloadsView: View {
    @Environment(AppModel.self) private var app
    @Environment(ToolsModel.self) private var tools

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 14) {
                if tools.toolsMissing { ToolsBanner() }
                SmartFieldView()
                if app.field.hasDetection {
                    DetectionCard()
                        .transition(.move(edge: .top).combined(with: .opacity))
                    ActionCluster()
                        .transition(.opacity)
                } else if case let .search(query) = app.field.detection {
                    Label("“\(query)” isn't a link. Paste a link from YouTube, SoundCloud, Bandcamp or another site.", systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 18)
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 22)
            .padding(.bottom, 16)
            .animation(.snappy, value: app.field.hasDetection)

            if !app.jobs.isEmpty {
                QueueListView()
            } else if app.field.hasDetection {
                Spacer()
            } else {
                EmptyStateView()
            }
        }
    }
}

/// Without its tools Cratedigger can't download anything: say so, and offer to install them.
private struct ToolsBanner: View {
    @Environment(ToolsModel.self) private var tools

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "shippingbox.fill").foregroundStyle(.tint).accessibilityHidden(true)
            Text(tools.isInstalling ? "Installing the helper tools…" : "Cratedigger needs its helper tools before it can download.")
            Spacer(minLength: 8)
            Button(tools.isInstalling ? "Show Progress…" : "Install…") { tools.offerOnboarding() }
        }
        .padding(12)
        .background(.regularMaterial, in: .rect(cornerRadius: 12))
    }
}

/// The capsule you paste into. Return downloads with the current preset.
struct SmartFieldView: View {
    @Environment(AppModel.self) private var app
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var field = app.field
        HStack(spacing: 12) {
            Image(systemName: "link")
                .font(.title3)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Paste a link — song, video, playlist, channel… or several", text: $field.text)
                .textFieldStyle(.plain)
                .font(.title3)
                .focused($focused)
                .onSubmit { field.download() }
                .accessibilityLabel("Link")
            if field.text.isEmpty {
                Button("Paste") {
                    app.take(urls: [], texts: NSPasteboard.general.string(forType: .string).map { [$0] } ?? [])
                }
                .buttonStyle(.glass)
                .help("Paste the link from the clipboard (⌘V works too)")
            } else {
                Button {
                    field.reset()
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.title3)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tertiary)
                .help("Clear")
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .glassEffect(.regular.interactive(), in: .capsule)
        .onAppear { focused = true }
        .onChange(of: field.text) { _, text in
            // A single line, whatever was pasted.
            if text.contains(where: \.isNewline) { field.text = text.split(whereSeparator: \.isNewline).joined(separator: " ") }
        }
    }
}

/// What the link is (regular material, not glass: it is content).
struct DetectionCard: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch app.field.detection {
            case let .probing(classification):
                ProbingCard(classification: classification, progress: app.field.progress)
            case let .ready(classification, result):
                ReadyCard(classification: classification, result: result)
            case let .failed(_, diagnosis):
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(diagnosis.title).font(.headline)
                        Text(diagnosis.message).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Spacer(minLength: 12)
                    ErrorActionButton(diagnosis: diagnosis)
                    if ![.retry, .retryLater].contains(diagnosis.action) { Button("Try Again") { app.field.tryAgain() } }
                }
                .frame(minHeight: 60, alignment: .leading)
            case let .links(urls):
                Label("\(Format.count(urls.count, "link")) — each becomes its own download", systemImage: "link.badge.plus")
                    .frame(minHeight: 44, alignment: .leading)
            case .idle, .search:
                EmptyView()
            }
            ListChoice()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
    }
}

/// While a link is looked at: for lists the title right away, and how much was found.
private struct ProbingCard: View {
    @Environment(AppModel.self) private var app
    let classification: Classification
    let progress: ProbeProgress?

    var body: some View {
        HStack(spacing: 12) {
            if let head = progress?.head {
                Thumbnail(url: head.thumbnailURL, square: true, height: 60)
                VStack(alignment: .leading, spacing: 3) {
                    Text(FolderNaming.stripTabSuffix(head.title)).font(.headline).lineLimit(1)
                    scanning
                }
            } else {
                scanning
            }
            Spacer()
        }
        .frame(minHeight: 60)
    }

    private var scanning: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            if let found = progress?.found, found > 0 {
                Text("Scanning… \(found.formatted()) found").monospacedDigit()
            } else {
                Text("Looking at this \(classification.kindLabel)…")
            }
            if app.field.startsWhenReady { Text("The download starts as soon as it's known.") }
        }
        .foregroundStyle(.secondary)
    }
}

/// Which list of a channel, or the whole playlist a video was opened from (SPEC §6).
private struct ListChoice: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if let choice = app.field.channelTabs {
            Picker("Tab", selection: Binding(get: { choice.selected }, set: { app.field.choose(tab: $0) })) {
                ForEach(choice.tabs, id: \.self) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Which of the channel's lists to download")
        } else if let whole = app.field.isWholePlaylist {
            Picker("Download", selection: Binding(get: { whole }, set: { app.field.choose(wholePlaylist: $0) })) {
                Text(app.field.mode == .music ? "This song" : "This video").tag(false)
                Text(app.field.playlistCount.map { "Whole playlist (\($0.formatted()))" } ?? "Whole playlist").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
    }
}

private struct ReadyCard: View {
    @Environment(AppModel.self) private var app
    let classification: Classification
    let result: ProbeResult

    var body: some View {
        let square: Bool = {
            if case .collection = result { return true } // avatars and album covers are square
            return app.field.mode == .music
        }()
        HStack(alignment: .top, spacing: 14) {
            Thumbnail(url: result.thumbnailURL, square: square, height: 88)
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .lineLimit(2)
                if let by { Text(by).foregroundStyle(.secondary).lineLimit(1) }
                HStack(spacing: 10) {
                    KindChip(text: kindText)
                    if case let .item(item) = result, let duration = item.duration {
                        Label(Format.duration(duration), systemImage: "clock").foregroundStyle(.secondary).monospacedDigit()
                    }
                    if let request, let size = SizeEstimate.bytes(request, result, archived: archived) {
                        Label("about \(Format.bytes(size))", systemImage: "internaldrive").foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
                if let request { QualityBadge(verdict: verdict(request)) }
            }
            Spacer(minLength: 0)
        }
    }

    private var request: JobRequest? { app.field.plannedRequest }

    /// What a re-run wouldn't download again.
    private var archived: Set<String> {
        guard let request, request.usesArchive else { return [] }
        return ArchiveFile.ids(in: request.archiveFile)
    }

    private func verdict(_ request: JobRequest) -> QualityVerdict {
        if case let .item(item) = result {
            return QualityVerdict.predict(for: item, format: ArgumentBuilder.effectiveFormat(for: request))
        }
        return QualityVerdict.expected(for: request)
    }

    /// "Discos Viajantes - Videos" → "Discos Viajantes".
    private var title: String {
        if case .collection = result { return FolderNaming.stripTabSuffix(result.title) }
        return result.title
    }

    private var by: String? {
        switch result {
        case let .item(item): item.artist ?? item.channel ?? item.uploader
        case let .collection(collection): collection.channel ?? collection.uploader
        }
    }

    private var kindText: String {
        guard case let .collection(collection) = result else { return classification.kindLabel }
        let noun = classification.kind == .artistReleases ? "release" : (app.field.mode == .music ? "track" : "video")
        return "\(classification.kindLabel) · \(Format.count(collection.entryCount, noun))"
    }
}

/// Mode, preset, folder, options and the Download button, as one glass group.
struct ActionCluster: View {
    @Environment(AppModel.self) private var app
    @State private var showOptions = false
    @Namespace private var glass

    var body: some View {
        @Bindable var field = app.field
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                Picker("Mode", selection: Binding(get: { field.mode }, set: { field.setMode($0) })) {
                    Text("Music").tag(MediaMode.music)
                    Text("Video").tag(MediaMode.video)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help("Music saves audio with cover and tags; Video saves the picture too")

                Picker("Preset", selection: Binding(get: { field.format }, set: { field.format = $0 })) {
                    ForEach(OutputFormat.allCases.filter { $0.mode == field.mode }, id: \.self) { format in
                        Text(format.displayName).tag(format)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                // Shrinks (truncating its label) before the row gets wider than the window.
                .frame(minWidth: 120, maxWidth: 240)
                .help("Preset: how the download is converted and tagged")

                Button {
                    chooseFolder()
                } label: {
                    Label(folderName, systemImage: "folder")
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(minWidth: 60, maxWidth: 240)
                }
                .buttonStyle(.glass)
                .glassEffectID("folder", in: glass)
                .help(field.destinationFolder ?? "Destination folder")

                Button("Options", systemImage: "slider.horizontal.3") {
                    field.waitForDownload()
                    showOptions = true
                }
                    .buttonStyle(.glass)
                    .glassEffectID("options", in: glass)
                    .fixedSize()
                    .help("Numbering, cover, tags, filters, pace…")

                Spacer(minLength: 0)

                Button {
                    field.download()
                } label: {
                    Label(field.isAdding ? "Adding…" : "Download", systemImage: "arrow.down.circle.fill")
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.glassProminent)
                .glassEffectID("download", in: glass)
                .controlSize(.large)
                .fixedSize()
                .keyboardShortcut(.defaultAction)
                .disabled(!field.canDownload)
                .help(app.readyToDownload ? "Download with the chosen preset (Return)" : "The helper tools aren't ready yet")
            }
        }
        .sheet(isPresented: $showOptions) { OptionsSheet() }
    }

    private var folderName: String {
        guard let folder = app.field.destinationFolder else { return "Folder" }
        return URL(filePath: folder).lastPathComponent
    }

    private func chooseFolder() {
        if let folder = app.chooseFolder() { app.field.customBaseFolder = folder }
    }
}

/// First launch or empty queue: one symbol, one line, example chips.
struct EmptyStateView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "arrow.down.circle.dotted")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text("Paste a link to download music or video.")
                .font(.title3)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                example("Try a song", "https://www.youtube.com/watch?v=BHcfpV8vUZU")
                example("Try a channel", "https://www.youtube.com/@discodelic_discos_viajantes/videos")
            }
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func example(_ title: String, _ link: String) -> some View {
        Button(title) { app.field.text = link }
            .buttonStyle(.bordered)
            .help(link)
    }
}
