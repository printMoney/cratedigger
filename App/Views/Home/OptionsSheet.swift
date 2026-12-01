import AppKit
import CratediggerKit
import SwiftUI

/// Options for the current download, only when asked (SPEC §14).
struct OptionsSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var field = app.field
        VStack(spacing: 0) {
            Form {
                if field.format.mode == .music {
                    Section("Files") {
                        Picker("Numbering", selection: $field.options.numbering) {
                            Text("Automatic").tag(Numbering.automatic)
                            Text("None").tag(Numbering.none)
                            Text("Playlist order").tag(Numbering.playlistOrder)
                            Text("Oldest first (channels)").tag(Numbering.chronological)
                            Text("Upload date").tag(Numbering.uploadDate)
                        }
                        Picker("Cover", selection: $field.options.cover) {
                            Text("Square when it's clearly square art").tag(CoverMode.auto)
                            Text("Always square").tag(CoverMode.square)
                            Text("Keep the original picture").tag(CoverMode.original)
                        }
                        if field.format == .mp3 {
                            Picker("MP3 quality", selection: $field.options.mp3Quality) {
                                Text("Variable, best (V0)").tag(MP3Quality.v0)
                                Text("Constant 320 kbps (for CDJs)").tag(MP3Quality.cbr320)
                            }
                        }
                        if field.format == .lossless {
                            Picker("Lossless format", selection: $field.options.losslessCodec) {
                                Text("ALAC (Apple)").tag(LosslessCodec.alac)
                                Text("FLAC").tag(LosslessCodec.flac)
                            }
                        }
                    }
                    Section("Tags") {
                        Toggle("Tidy titles (remove “Official Video”, “HQ”…)", isOn: $field.options.tidyTitles)
                        Toggle("Year from the title, e.g. “(1974)”", isOn: $field.options.yearFromTitle)
                        Toggle("Channel name as album for channel archives", isOn: $field.options.albumFromChannel)
                        Toggle("Full description in the comment (instead of the link)", isOn: $field.options.descriptionInComment)
                        Toggle("SponsorBlock: cut non-music parts", isOn: $field.options.sponsorBlock)
                    }
                } else {
                    Section("Video") {
                        Picker("Highest resolution", selection: $field.options.resolutionCap) {
                            Text("Best available").tag(ResolutionCap.none)
                            Text("720p").tag(ResolutionCap.p720)
                            Text("1080p").tag(ResolutionCap.p1080)
                            Text("1440p").tag(ResolutionCap.p1440)
                            Text("4K").tag(ResolutionCap.p2160)
                        }
                        SubtitleLanguagesField(languages: $field.options.subtitles.languages, prompt: "e.g. en, de")
                        Toggle("Include automatic subtitles", isOn: $field.options.subtitles.includeAutomatic)
                        Toggle("Embed chapters", isOn: $field.options.embedChapters)
                        Toggle("SponsorBlock: mark sponsor segments as chapters", isOn: $field.options.sponsorBlock)
                    }
                }

                if case let .ready(classification, .collection(collection)) = field.detection, classification.kind.isCollection || collection.entryCount > 1 {
                    FiltersSection(collection: collection)
                }

                Section("Advanced") {
                    Picker("Pace", selection: $field.options.pace) {
                        ForEach(Pace.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    LabeledContent("Extra yt-dlp arguments") {
                        TextField("Extra yt-dlp arguments", text: $field.options.extraArguments, prompt: Text("e.g. --limit-rate 2M"))
                            .labelsHidden()
                            .font(.body.monospaced())
                            .multilineTextAlignment(.trailing)
                    }
                    if let warning = extraArgumentsWarning {
                        Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.caution)
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Button("Copy Command") { copyCommand() }
                    .help("The exact yt-dlp command, ready for Terminal")
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        // Fits into the smallest window.
        .frame(width: 560, height: 560)
    }

    private var extraArgumentsWarning: String? {
        let text = app.field.options.extraArguments.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        guard let words = try? ShellQuote.split(text) else { return "These arguments can't be read: check the quotes." }
        return ShellQuote.runsCommands(words) ? "--exec runs commands on your Mac. Only use it if you know what it does." : nil
    }

    private func copyCommand() {
        guard let request = app.field.plannedRequest else { return }
        var context = app.buildContext // with proxy, cookies and speed limit
        context.tempFolder = app.paths.partialFolder(forJob: UUID()).path
        do {
            let arguments = try ArgumentBuilder.arguments(for: request, context: context)
            app.copy(ArgumentBuilder.commandLine(arguments: arguments, tools: app.tools.toolPaths))
        } catch {
            app.say("Can't build the command", "The extra yt-dlp arguments can't be read: check the quotes.")
        }
    }
}

/// Filters and the item picker for playlists and channels (SPEC §8: by id, date,
/// duration and title, which keeps the global numbering).
private struct FiltersSection: View {
    @Environment(AppModel.self) private var app
    let collection: ProbeCollection
    @State private var newest = 10

    var body: some View {
        @Bindable var field = app.field
        Section("Which items") {
            optionalDate("Uploaded on or after", \.uploadedOnOrAfter)
            optionalDate("Uploaded on or before", \.uploadedOnOrBefore)
            HStack {
                TextField("Shortest (minutes)", value: minutes(\.minDuration), format: .number, prompt: Text("any"))
                TextField("Longest (minutes)", value: minutes(\.maxDuration), format: .number, prompt: Text("any"))
            }
            TextField("Title contains", text: text(\.titleContains), prompt: Text("e.g. live"))
            TextField("Title doesn't contain", text: text(\.titleExcludes), prompt: Text("e.g. #shorts"))
            TextField("Stop after", value: $field.options.filters.maxDownloads, format: .number, prompt: Text("all"))
        }
        if !collection.entries.isEmpty {
            Section {
                HStack {
                    Button("Select All") { field.options.filters.selectedIDs = nil }
                    Button("None") { field.options.filters.selectedIDs = [] }
                    Spacer()
                    Stepper("\(isChannel ? "Newest" : "First") \(newest)", value: $newest, in: 1...max(1, collection.entries.count))
                        .monospacedDigit()
                        .fixedSize()
                    Button("Select") { field.options.filters.selectedIDs = Array(collection.entries.prefix(newest).map(\.id)) }
                }
                List(collection.entries) { entry in
                    Toggle(isOn: selected(entry.id)) {
                        HStack {
                            Text(entry.title ?? entry.id).lineLimit(1)
                            Spacer()
                            if let duration = entry.duration { Text(Format.duration(duration)).foregroundStyle(.secondary).monospacedDigit() }
                        }
                    }
                }
                .frame(height: 200)
                .accessibilityLabel("Items")
            } header: {
                Text("Pick items (\(selectionSummary))")
            }
        }
    }

    /// Channels list their newest upload first; playlists keep their own order.
    private var isChannel: Bool { app.field.plannedRequest?.kind == .channel }

    private var selectionSummary: String {
        guard let ids = app.field.options.filters.selectedIDs else { return "all \(collection.entries.count.formatted())" }
        return "\(ids.count.formatted()) of \(collection.entries.count.formatted())"
    }

    private func selected(_ id: String) -> Binding<Bool> {
        Binding {
            app.field.options.filters.selectedIDs?.contains(id) ?? true
        } set: { isOn in
            var ids = app.field.options.filters.selectedIDs ?? collection.entries.map(\.id)
            if isOn { if !ids.contains(id) { ids.append(id) } } else { ids.removeAll { $0 == id } }
            app.field.options.filters.selectedIDs = ids.count == collection.entries.count ? nil : ids
        }
    }

    private func text(_ path: WritableKeyPath<FilterOptions, String?>) -> Binding<String> {
        Binding { app.field.options.filters[keyPath: path] ?? "" } set: { app.field.options.filters[keyPath: path] = $0.isEmpty ? nil : $0 }
    }

    private func minutes(_ path: WritableKeyPath<FilterOptions, Int?>) -> Binding<Int?> {
        Binding { app.field.options.filters[keyPath: path].map { $0 / 60 } } set: { app.field.options.filters[keyPath: path] = $0.map { $0 * 60 } }
    }

    /// yyyyMMdd strings, as yt-dlp's upload_date.
    private func optionalDate(_ title: String, _ path: WritableKeyPath<FilterOptions, String?>) -> some View {
        let formatter = DateFormatter()
        // The day the picker shows is the day that counts (it works in the Mac's time zone).
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd"
        let isOn = Binding { app.field.options.filters[keyPath: path] != nil } set: {
            app.field.options.filters[keyPath: path] = $0 ? formatter.string(from: Date()) : nil
        }
        let date = Binding { app.field.options.filters[keyPath: path].flatMap(formatter.date(from:)) ?? Date() } set: {
            app.field.options.filters[keyPath: path] = formatter.string(from: $0)
        }
        return HStack {
            Toggle(title, isOn: isOn)
            if isOn.wrappedValue {
                DatePicker(title, selection: date, displayedComponents: .date).labelsHidden()
            }
        }
    }
}
