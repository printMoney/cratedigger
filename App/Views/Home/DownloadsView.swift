import AppKit
import CratediggerKit
import SwiftUI

/// Downloads: hero smart field, detection card, action cluster, queue (SPEC §14).
struct DownloadsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let sections = QueueSections(app.jobs)
        Group {
            if !sections.isEmpty {
                QueueListView(sections: sections)
            } else if app.field.hasDetection {
                Color.clear
            } else {
                EmptyStateView(hasHistory: !app.jobs.isEmpty)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The controls float: the queue scrolls away underneath them.
        .safeAreaBar(edge: .top, spacing: 0) { DownloadControls() }
        .scrollEdgeEffectStyle(.hard, for: .top)
        // Nothing scrolls there: no line under the title.
        .toolbarBackgroundVisibility(sections.isEmpty ? .hidden : .automatic, for: .windowToolbar)
    }
}

/// The floating controls: the link field, what the link is, what to do with it. One glass
/// group, so that Paste turns into Download when a link is there.
private struct DownloadControls: View {
    @Environment(AppModel.self) private var app
    @Environment(ToolsModel.self) private var tools
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var glass

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            VStack(spacing: 12) {
                if tools.toolsMissing { ToolsBanner() }
                SmartFieldView(glass: glass)
                if app.field.hasDetection {
                    DetectionCard()
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    ActionCluster(glass: glass)
                } else if case let .search(query) = app.field.detection {
                    Label("“\(query)” isn't a link. Paste a link from YouTube, SoundCloud, Bandcamp or another site.", systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 18)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .animation(.snappy, value: app.field.hasDetection)
        .onChange(of: app.field.detection) { announce() }
    }

    /// VoiceOver doesn't see a card slide in.
    private func announce() {
        let text: String? = switch app.field.detection {
        case let .ready(classification, result): "\(classification.kindLabel): \(result.title)"
        case let .failed(_, diagnosis): "\(diagnosis.title). \(diagnosis.message)"
        case let .links(urls): localized("\(urls.count) links")
        case .idle, .search, .probing: nil
        }
        if let text { AccessibilityNotification.Announcement(text).post() }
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
    let glass: Namespace.ID
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var field = app.field
        HStack(spacing: 12) {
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
                Button {
                    field.reset()
                    focused = true
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.title3)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Clear")
                .accessibilityLabel("Clear")
                // Always there, so the text doesn't move when it appears.
                .opacity(field.text.isEmpty ? 0 : 1)
                .disabled(field.text.isEmpty)
            }
            .padding(.horizontal, 18)
            .frame(height: 52)
            .glassEffect(.regular.interactive(), in: .capsule)
            .glassEffectID("field", in: glass)
            if field.text.isEmpty {
                Button {
                    app.take(urls: [], texts: NSPasteboard.general.string(forType: .string).map { [$0] } ?? [])
                } label: {
                    Label("Paste", systemImage: "doc.on.clipboard").padding(.horizontal, 6).frame(height: 40)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .glassEffectID("action", in: glass)
                .fixedSize()
                .help("Paste the link from the clipboard (⌘V works too)")
            }
        }
        .animation(.snappy, value: field.text.isEmpty)
        .onAppear { focused = true }
        .onChange(of: app.fieldFocusRequest) { focused = true }
        .onChange(of: field.text) { _, text in
            // A single line, whatever was pasted.
            if text.contains(where: \.isNewline) { field.text = text.split(whereSeparator: \.isNewline).joined(separator: " ") }
        }
    }
}

/// What the link is (regular material, not glass: it is content).
struct DetectionCard: View {
    /// The same while a link is looked at, known or unreadable: nothing jumps.
    static let contentHeight: CGFloat = 92
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Group {
                switch app.field.detection {
                case let .probing(classification):
                    ProbingCard(classification: classification, progress: app.field.progress)
                case let .ready(classification, result):
                    ReadyCard(classification: classification, result: result)
                case let .failed(_, diagnosis):
                    FailedCard(diagnosis: diagnosis)
                case let .links(urls):
                    LinksCard(urls: urls)
                case .idle, .search:
                    EmptyView()
                }
            }
            .frame(maxWidth: .infinity, minHeight: Self.contentHeight, alignment: .leading)
            ListChoice()
        }
        .padding(14)
        .background(.regularMaterial, in: .rect(cornerRadius: 18))
    }
}

/// Several links at once.
private struct LinksCard: View {
    let urls: [URL]

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "link.badge.plus")
                .font(.system(size: 30))
                .foregroundStyle(.secondary)
                .frame(width: DetectionCard.contentHeight)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(urls.count) links — each becomes its own download").font(.title3.weight(.semibold))
                Text(sites).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    /// "youtube.com, soundcloud.com"
    private var sites: String {
        var seen: [String] = []
        for url in urls {
            let host = (url.host() ?? "").replacing(/^www\./, with: "")
            if !host.isEmpty, !seen.contains(host) { seen.append(host) }
        }
        return seen.formatted(.list(type: .and, width: .narrow))
    }
}

/// Why a link can't be read, with what helps.
private struct FailedCard: View {
    @Environment(AppModel.self) private var app
    let diagnosis: Diagnosis

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 30))
                .foregroundStyle(.orange)
                .frame(width: DetectionCard.contentHeight)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(diagnosis.title).font(.title3.weight(.semibold))
                Text(diagnosis.message).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Spacer(minLength: 12)
            ErrorActionButton(diagnosis: diagnosis)
            if ![.retry, .retryLater].contains(diagnosis.action) { Button("Try Again") { app.field.tryAgain() } }
        }
    }
}

/// While a link is looked at: for lists the title right away, and how much was found.
private struct ProbingCard: View {
    @Environment(AppModel.self) private var app
    let classification: Classification
    let progress: ProbeProgress?

    var body: some View {
        HStack(spacing: 14) {
            Thumbnail(url: progress?.head?.thumbnailURL, height: DetectionCard.contentHeight)
            VStack(alignment: .leading, spacing: 6) {
                if let head = progress?.head {
                    Text(FolderNaming.stripTabSuffix(head.title)).font(.title3.weight(.semibold)).lineLimit(1)
                }
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    if let found = progress?.found, found > 0 {
                        Text("Scanning… \(found) found").monospacedDigit()
                    } else {
                        Text("Looking at this \(classification.kindLabel)…")
                    }
                    if app.field.startsWhenReady { Text("Starts downloading when ready.") }
                }
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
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
                Text(app.field.playlistCount.map { "Whole playlist (\($0))" } ?? "Whole playlist").tag(true)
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
        HStack(spacing: 14) {
            Thumbnail(url: result.thumbnailURL, square: square, height: DetectionCard.contentHeight)
            VStack(alignment: .leading, spacing: 5) {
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
        let name: String? = switch result {
        case let .item(item): item.artist ?? item.channel ?? item.uploader
        case let .collection(collection): collection.channel ?? collection.uploader
        }
        return name == title ? nil : name
    }

    private var kindText: String {
        guard case let .collection(collection) = result else { return classification.kindLabel }
        let count = collection.entryCount
        let items = if classification.kind == .artistReleases {
            count == 1 ? localized("1 release") : localized("\(count) releases")
        } else if app.field.mode == .music {
            count == 1 ? localized("1 track") : localized("\(count) tracks")
        } else {
            count == 1 ? localized("1 video") : localized("\(count) videos")
        }
        return "\(classification.kindLabel) · \(items)"
    }
}

/// Mode, preset, folder, options and the Download button, as one glass group.
struct ActionCluster: View {
    @Environment(AppModel.self) private var app
    let glass: Namespace.ID
    @State private var showOptions = DemoOptions.showsOptions

    var body: some View {
        @Bindable var field = app.field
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
            .glassEffectID("action", in: glass)
            .controlSize(.large)
            .fixedSize()
            .keyboardShortcut(.defaultAction)
            .disabled(!field.canDownload)
            .help(app.readyToDownload ? "Download with the chosen preset (Return)" : "The helper tools aren't ready yet")
        }
        .sheet(isPresented: $showOptions) { OptionsSheet() }
    }

    private var folderName: String {
        guard let folder = app.field.destinationFolder else { return localized("Folder") }
        return URL(filePath: folder).lastPathComponent
    }

    private func chooseFolder() {
        if let folder = app.chooseFolder() { app.field.customBaseFolder = folder }
    }
}

/// First launch or empty queue: one symbol, one line, example chips.
struct EmptyStateView: View {
    @Environment(AppModel.self) private var app
    /// Earlier downloads are in the Library.
    var hasHistory = false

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
            if hasHistory {
                Button("Show Earlier Downloads") { app.selection = .library }
                    .buttonStyle(.link)
                    .help("Opens the Library")
            }
            HStack(spacing: 10) {
                example("Try a song", "https://www.youtube.com/watch?v=BHcfpV8vUZU")
                example("Try a channel", "https://www.youtube.com/@discodelic_discos_viajantes/videos")
            }
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func example(_ title: LocalizedStringKey, _ link: String) -> some View {
        Button(title) { app.field.text = link }
            .buttonStyle(.bordered)
            .help(link)
    }
}
