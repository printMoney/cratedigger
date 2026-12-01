import AppKit
import CratediggerKit
import QuickLook
import SwiftUI

/// Library: every finished file with search, sort and its actions (SPEC §14).
struct LibraryView: View {
    @Environment(AppModel.self) private var app
    @State private var search = ""
    @State private var sort = [KeyPathComparator(\LibraryEntry.date, order: .reverse)]
    @AppStorage("libraryColumns", store: .app) private var columns = TableColumnCustomization<LibraryEntry>()
    @State private var selection = Set<LibraryEntry.ID>()
    @State private var preview: URL?
    /// What Quick Look can page through. It must contain `preview`: SwiftUI crashes otherwise
    /// (e.g. a right-click on a row that isn't selected).
    @State private var previewFiles: [URL] = []
    @State private var trashRequest: [LibraryEntry] = []
    /// ⌫: off the list only, or the file too.
    @State private var removeRequest: [LibraryEntry] = []
    @FocusState private var searchFocused: Bool

    var body: some View {
        let rows = app.library.filter { $0.matches(search) }.sorted(using: sort)
        Table(rows, selection: $selection, sortOrder: $sort, columnCustomization: $columns) {
            // Ideal widths (plus about 17 pt each) fit the smallest window. A right-click on the
            // header shows or hides columns.
            TableColumn("Title", value: \.title) { row in
                if isMissing(row) {
                    Label(row.title, systemImage: "questionmark.circle")
                        .foregroundStyle(.secondary)
                        .help("The file isn't there any more: it was moved, renamed or deleted.")
                        .accessibilityLabel("\(row.title), file not found")
                } else {
                    Text(row.title)
                }
            }
            .width(min: 110, ideal: 136)
            .customizationID("title")
            TableColumn("Artist", value: \.artist).width(min: 70, ideal: 96).customizationID("artist")
            TableColumn("Kind", value: \.kind).width(min: 40, ideal: 42).customizationID("kind")
            TableColumn("Format", value: \.format) { row in
                Text(row.format).help(row.quality)
            }
            .width(min: 44, ideal: 46)
            .customizationID("format")
            TableColumn("Size", value: \.size) { row in
                Text(row.size > 0 ? Format.bytes(row.size) : "").monospacedDigit()
            }
            .width(min: 54, ideal: 56)
            .customizationID("size")
            TableColumn("Date", value: \.date) { row in
                Text(row.date.formatted(date: .numeric, time: .shortened)).monospacedDigit()
            }
            .width(min: 90, ideal: 130)
            .customizationID("date")
            TableColumn("Folder", value: \.folder).width(min: 60, ideal: 78).customizationID("folder")
            TableColumn("Quality", value: \.quality).width(min: 100, ideal: 170).customizationID("quality").defaultVisibility(.hidden)
        }
        .accessibilityLabel("Library")
        .contextMenu(forSelectionType: LibraryEntry.ID.self) { ids in
            let picked = rows.filter { ids.contains($0.id) }
            Button("Quick Look") { quickLook(picked) }
            Button("Show in Finder") { app.reveal(files: picked.map(\.file)) }
            Button("Copy Link") { app.copyLinks(picked) }
            if picked.count == 1, let row = picked.first {
                Menu("Download Again as") {
                    ForEach(OutputFormat.allCases, id: \.self) { format in
                        Button(format.displayName) { app.downloadAgain(row, as: format) }
                    }
                }
            }
            Divider()
            Button("Remove from List") { app.forget(picked) }
            Button("Move to Trash…", role: .destructive) { trashRequest = picked }
        } primaryAction: { ids in
            for row in rows where ids.contains(row.id) { NSWorkspace.shared.open(row.file) }
        }
        .searchable(text: $search, placement: .toolbar, prompt: "Search the Library")
        .searchFocused($searchFocused)
        .onChange(of: app.wantsSearchFocus, initial: true) {
            guard app.wantsSearchFocus else { return }
            app.wantsSearchFocus = false
            searchFocused = true
        }
        .onKeyPress(.space) {
            let picked = rows.filter { selection.contains($0.id) }
            guard !picked.isEmpty else { return .ignored }
            quickLook(picked)
            return .handled
        }
        .onDeleteCommand { removeRequest = rows.filter { selection.contains($0.id) } }
        .focusedSceneValue(\.selectedFiles, rows.filter { selection.contains($0.id) }.map(\.file))
        .quickLookPreview($preview, in: previewFiles)
        .confirmationDialog(removeRequest.count == 1 ? "Remove “\(removeRequest[0].title)”?" : "Remove \(removeRequest.count) files?",
                            isPresented: Binding(get: { !removeRequest.isEmpty }, set: { if !$0 { removeRequest = [] } })) {
            Button("Remove from List") {
                app.forget(removeRequest)
                removeRequest = []
            }
            Button("Move to Trash", role: .destructive) {
                app.trash(removeRequest)
                removeRequest = []
            }
        } message: {
            Text("Removing from the list keeps the files where they are.")
        }
        .confirmationDialog(trashTitle, isPresented: Binding(get: { !trashRequest.isEmpty }, set: { if !$0 { trashRequest = [] } })) {
            Button("Move to Trash", role: .destructive) {
                app.trash(trashRequest)
                trashRequest = []
            }
        } message: {
            Text("You can get them back from the Trash until you empty it.")
        }
        // Now, when files come and go here, and after a visit to Finder.
        .task(id: app.library.count) { await app.checkLibraryFiles() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await app.checkLibraryFiles() }
        }
        .overlay {
            if rows.isEmpty {
                ContentUnavailableView(search.isEmpty ? "Nothing downloaded yet" : "No matches",
                                       systemImage: search.isEmpty ? "music.note.list" : "magnifyingglass",
                                       description: Text(search.isEmpty ? "Finished downloads appear here." : "Try another word."))
            }
        }
    }

    private func isMissing(_ row: LibraryEntry) -> Bool { app.missingFiles.contains(row.file.path) }

    private var trashTitle: String {
        trashRequest.count == 1 ? localized("Move “\(trashRequest[0].title)” to the Trash?") : localized("Move \(trashRequest.count) files to the Trash?")
    }

    private func quickLook(_ picked: [LibraryEntry]) {
        let files = picked.map(\.file).filter { FileManager.default.fileExists(atPath: $0.path) }
        guard let first = files.first else {
            app.say(localized("File not found"), localized("It was moved, renamed or deleted since the download."))
            return
        }
        previewFiles = files
        preview = first
    }
}
