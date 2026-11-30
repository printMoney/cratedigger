import AppKit
import CratediggerKit
import SwiftUI

/// Settings ▸ Music: default preset, folder, filename template with live preview,
/// numbering, cover and tag rules (SPEC §14).
struct MusicSettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var settings
    /// The template while it is typed, for the preview.
    @State private var templateDraft: String?

    var body: some View {
        @Bindable var settings = settings
        @Bindable var field = app.field
        Form {
            Section("Downloads") {
                Picker("Preset", selection: $field.musicFormat) {
                    ForEach(OutputFormat.allCases.filter { $0.mode == .music }, id: \.self) { Text($0.displayName).tag($0) }
                }
                FolderRow(title: "Folder", folder: $settings.musicFolder, standard: app.basePaths.musicFolder)
                if field.musicFormat == .mp3 {
                    Picker("MP3 quality", selection: $settings.musicOptions.mp3Quality) {
                        Text("Variable, best (V0)").tag(MP3Quality.v0)
                        Text("Constant 320 kbps (for CDJs)").tag(MP3Quality.cbr320)
                    }
                }
                if field.musicFormat == .lossless {
                    Picker("Lossless format", selection: $settings.musicOptions.losslessCodec) {
                        Text("ALAC (Apple)").tag(LosslessCodec.alac)
                        Text("FLAC").tag(LosslessCodec.flac)
                    }
                }
            }
            Section("File names") {
                Picker("Numbering", selection: $settings.musicOptions.numbering) {
                    Text("Automatic").tag(Numbering.automatic)
                    Text("None").tag(Numbering.none)
                    Text("Playlist order").tag(Numbering.playlistOrder)
                    Text("Oldest first (channels)").tag(Numbering.chronological)
                    Text("Upload date").tag(Numbering.uploadDate)
                }
                Toggle("Add the upload date", isOn: $settings.musicOptions.datePrefix)
                Toggle("Add the video ID, e.g. [BHcfpV8vUZU]", isOn: $settings.musicOptions.appendID)
                CommitField(title: "Own template", value: Binding(
                    get: { settings.musicOptions.customTemplate ?? "" },
                    set: { settings.musicOptions.customTemplate = $0.isEmpty ? nil : $0 }
                ), prompt: "automatic", monospaced: true, problem: InputCheck.templateProblem,
                   normalize: { $0.trimmingCharacters(in: .whitespaces) }, onDraft: { templateDraft = $0 })
                TemplatePreviewRows(options: previewOptions, ext: field.musicFormat == .mp3 ? "mp3" : "m4a")
            }
            Section("Cover and tags") {
                Picker("Cover", selection: $settings.musicOptions.cover) {
                    Text("Square when it's clearly square art").tag(CoverMode.auto)
                    Text("Always square").tag(CoverMode.square)
                    Text("Keep the original picture").tag(CoverMode.original)
                }
                Toggle("Tidy titles (remove “Official Video”, “HQ”…)", isOn: $settings.musicOptions.tidyTitles)
                Toggle("Year from the title, e.g. “(1974)”", isOn: $settings.musicOptions.yearFromTitle)
                Toggle("Channel name as album for channel archives", isOn: $settings.musicOptions.albumFromChannel)
                Toggle("Full description in the comment (instead of the link)", isOn: $settings.musicOptions.descriptionInComment)
                Toggle("Clear the genre", isOn: $settings.musicOptions.clearGenre)
                Toggle("SponsorBlock: cut non-music parts", isOn: $settings.musicOptions.sponsorBlock)
            }
        }
        .formStyle(.grouped)
        .frame(width: 620, height: 640)
    }

    private var previewOptions: DownloadOptions {
        var options = settings.musicOptions
        if let templateDraft { options.customTemplate = templateDraft.isEmpty ? nil : templateDraft }
        return options
    }
}

/// "en, de" as a list; counts when you leave the field.
struct SubtitleLanguagesField: View {
    @Binding var languages: [String]
    let prompt: String

    var body: some View {
        CommitField(title: "Subtitle languages", value: Binding(
            get: { languages.joined(separator: ", ") },
            set: { text in languages = Self.list(text) }
        ), prompt: prompt, normalize: { Self.list($0).joined(separator: ", ") })
    }

    private static func list(_ text: String) -> [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

/// Live file-name examples for a single, a playlist and a channel.
private struct TemplatePreviewRows: View {
    let options: DownloadOptions
    let ext: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            row("Song", .single, nil)
            row("Playlist", .playlist, 12)
            row("Channel", .channel, 214)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .textSelection(.enabled)
    }

    private func row(_ title: String, _ kind: LinkKind, _ count: Int?) -> some View {
        let numbering = EffectiveNumbering.resolve(options.numbering, kind: kind, itemCount: count, explicitNumber: nil)
        let template = FilenameTemplates.template(numbering: numbering, digits: FilenameTemplates.digits(forCount: count),
                                                  kind: kind, options: options)
        let name = TemplatePreview.render(template, fields: TemplatePreview.sampleFields(for: kind, ext: ext))
        return HStack(alignment: .firstTextBaseline) {
            Text(title).frame(width: 64, alignment: .leading)
            Text(name).lineLimit(1).truncationMode(.middle)
        }
    }
}

/// Settings ▸ Video.
struct VideoSettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        @Bindable var field = app.field
        Form {
            Section("Downloads") {
                Picker("Preset", selection: $field.videoFormat) {
                    ForEach(OutputFormat.allCases.filter { $0.mode == .video }, id: \.self) { Text($0.displayName).tag($0) }
                }
                FolderRow(title: "Folder", folder: $settings.moviesFolder, standard: app.basePaths.moviesFolder)
                Picker("Highest resolution", selection: $settings.videoOptions.resolutionCap) {
                    Text("Best available").tag(ResolutionCap.none)
                    Text("720p").tag(ResolutionCap.p720)
                    Text("1080p").tag(ResolutionCap.p1080)
                    Text("1440p").tag(ResolutionCap.p1440)
                    Text("4K").tag(ResolutionCap.p2160)
                }
            }
            Section("Extras") {
                SubtitleLanguagesField(languages: $settings.videoOptions.subtitles.languages, prompt: "none, e.g. en, de")
                Toggle("Include automatic subtitles", isOn: $settings.videoOptions.subtitles.includeAutomatic)
                Toggle("Embed chapters", isOn: $settings.videoOptions.embedChapters)
                Toggle("SponsorBlock: mark sponsor segments as chapters", isOn: $settings.videoOptions.sponsorBlock)
            }
        }
        .formStyle(.grouped)
        .frame(width: 620, height: 440)
    }
}

/// Settings ▸ Network: parallel jobs, speed limit, proxy, cookies (SPEC §13, §14).
struct NetworkSettingsView: View {
    @Environment(AppSettings.self) private var settings

    /// The ones yt-dlp can read (Arc isn't among them).
    private static let browsers = ["safari", "chrome", "firefox", "edge", "brave", "vivaldi", "opera", "chromium", "whale"]

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section("Downloads") {
                Stepper("Downloads at the same time: \(settings.parallelJobs)", value: $settings.parallelJobs, in: 1...6)
                Picker("Pace", selection: $settings.pace) {
                    ForEach(Pace.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .help("Pauses between items and requests: gentler is slower but less likely to trigger YouTube's bot checks.")
                CommitField(title: "Speed limit", value: $settings.rateLimit, prompt: "none, e.g. 2M",
                            problem: { $0.trimmingCharacters(in: .whitespaces).isEmpty || InputCheck.rateLimit($0) != nil ? nil : "Write it like 500K or 2M (bytes per second)." },
                            normalize: { InputCheck.rateLimit($0) ?? "" })
                    .help("Per download, in bytes per second: 500K, 2M …")
                CommitField(title: "Proxy", value: $settings.proxy, prompt: "none, e.g. socks5://127.0.0.1:1080",
                            problem: { $0.trimmingCharacters(in: .whitespaces).isEmpty || InputCheck.proxy($0) != nil ? nil : "Write it like http://host:port or socks5://host:port." },
                            normalize: { InputCheck.proxy($0) ?? "" })
            }
            Section {
                Picker("Cookies", selection: cookieChoice) {
                    Text("None").tag("none")
                    ForEach(Self.browsers, id: \.self) { Text("From \($0.capitalized)").tag("browser:\($0)") }
                    Text("From a cookies.txt file…").tag("file")
                }
                if case let .file(path) = settings.cookies {
                    LabeledContent("File", value: (path as NSString).abbreviatingWithTildeInPath)
                }
            } header: {
                Text("Cookies")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Cookies let Cratedigger see what your browser account sees: age-restricted, members-only and private playlists.")
                    Text("Firefox works without questions; Chrome-family browsers ask for Keychain access; Safari needs Full Disk Access for Cratedigger.")
                    Label("Using your main Google account for very large downloads can get it flagged; a secondary account is safer.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 620, height: 500)
    }

    private var cookieChoice: Binding<String> {
        Binding {
            switch settings.cookies {
            case .none: "none"
            case let .browser(name): "browser:\(name)"
            case .file: "file"
            }
        } set: { choice in
            if choice == "none" {
                settings.cookies = .none
            } else if choice.hasPrefix("browser:") {
                settings.cookies = .browser(String(choice.dropFirst("browser:".count)))
            } else {
                let panel = NSOpenPanel()
                panel.canChooseFiles = true
                panel.canChooseDirectories = false
                panel.message = "Choose a cookies.txt file (Netscape format)."
                if panel.runModal() == .OK, let url = panel.url { settings.cookies = .file(url.path) }
            }
        }
    }
}

/// Settings ▸ Advanced: extra arguments for every download, partial files, logs, reset.
struct AdvancedSettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var settings
    @State private var confirmReset = false

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                CommitField(title: "Extra yt-dlp arguments", value: $settings.extraArguments, prompt: "none", monospaced: true,
                            problem: { (try? ShellQuote.split($0)) == nil ? "These arguments can't be read: check the quotes." : nil },
                            normalize: { $0.trimmingCharacters(in: .whitespaces) })
                if let warning {
                    Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            } header: {
                Text("Every download")
            } footer: {
                Text("Added to every download, after Cratedigger's own arguments. They are split like a shell would, but never run through one.")
                    .foregroundStyle(.secondary)
            }
            Section {
                FolderRow(title: "Temporary files", folder: $settings.tempFolder, standard: app.basePaths.partialFiles)
                Toggle("Keep partial files when cancelling", isOn: $settings.keepPartialFiles)
            } header: {
                Text("Unfinished downloads")
            } footer: {
                Text("Kept partial files let Retry continue where Cancel stopped. They use disk space until the download is removed from the list.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Button("Open Logs Folder") { app.openLogsFolder() }
            } footer: {
                Text("One log for each download in the list, the same text as Show Log.").foregroundStyle(.secondary)
            }
            Section {
                Button("Reset All Settings…", role: .destructive) { confirmReset = true }
            } footer: {
                Text("Your downloads, the Library and the helper tools are not affected.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 620, height: 530)
        .confirmationDialog("Reset all settings?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) { app.resetAllSettings() }
        } message: {
            Text("Presets, folders, file names, tags, network, tool and temporary-file choices go back to their defaults.")
        }
    }

    private var warning: String? {
        let text = settings.extraArguments.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        guard let words = try? ShellQuote.split(text) else { return nil }
        return ShellQuote.runsCommands(words) ? "--exec runs commands on your Mac. Only use it if you know what it does." : nil
    }
}

/// A folder setting with Choose… and the standard folder as fallback.
struct FolderRow: View {
    let title: String
    @Binding var folder: URL?
    let standard: URL

    var body: some View {
        LabeledContent(title) {
            HStack {
                Text(((folder ?? standard).path as NSString).abbreviatingWithTildeInPath)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
                Button("Choose…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.canCreateDirectories = true
                    panel.directoryURL = folder ?? standard
                    if panel.runModal() == .OK { folder = panel.url }
                }
                if folder != nil {
                    Button("Standard") { folder = nil }
                        .help(standard.path)
                }
            }
        }
    }
}
