import AppKit
import CratediggerKit
import QuickLook
import SwiftUI

/// One finished file, for the Library table.
nonisolated struct LibraryRow: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let file: URL
    let format: String
    let badge: String
    let date: Date
    let folder: String
    let source: String
    let jobID: UUID
}

/// Library: every finished file with search and sort (SPEC §14). More actions in M4 part 2.
struct LibraryView: View {
    @Environment(AppModel.self) private var app
    @State private var search = ""
    @State private var sort = [KeyPathComparator(\LibraryRow.date, order: .reverse)]
    @State private var selection = Set<LibraryRow.ID>()
    @State private var preview: URL?
    @State private var trashRequest: [LibraryRow] = []

    var body: some View {
        Table(rows, selection: $selection, sortOrder: $sort) {
            TableColumn("Title", value: \.title).width(min: 180, ideal: 360)
            TableColumn("Format", value: \.format).width(min: 50, ideal: 60)
            TableColumn("Quality", value: \.badge).width(min: 110, ideal: 170)
            TableColumn("Date", value: \.date) { row in
                Text(row.date.formatted(date: .abbreviated, time: .shortened)).monospacedDigit()
            }
            .width(min: 120, ideal: 150)
            TableColumn("Folder", value: \.folder).width(min: 90, ideal: 140)
        }
        .contextMenu(forSelectionType: LibraryRow.ID.self) { ids in
            let picked = rows.filter { ids.contains($0.id) }
            Button("Quick Look") { preview = picked.first?.file }
            Button("Show in Finder") { reveal(ids) }
            Button("Copy Link") { app.copy(picked.map(\.source).joined(separator: "\n")) }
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
        .onKeyPress(.space) {
            guard let row = rows.first(where: { selection.contains($0.id) }) else { return .ignored }
            preview = row.file
            return .handled
        }
        .quickLookPreview($preview, in: rows.filter { selection.contains($0.id) }.map(\.file))
        .confirmationDialog(trashTitle, isPresented: Binding(get: { !trashRequest.isEmpty }, set: { if !$0 { trashRequest = [] } })) {
            Button("Move to Trash", role: .destructive) {
                app.trash(trashRequest)
                trashRequest = []
            }
        } message: {
            Text("You can get them back from the Trash until you empty it.")
        }
        .overlay {
            if rows.isEmpty {
                ContentUnavailableView(search.isEmpty ? "Nothing downloaded yet" : "No matches",
                                       systemImage: search.isEmpty ? "music.note.list" : "magnifyingglass",
                                       description: Text(search.isEmpty ? "Finished downloads appear here." : "Try another word."))
            }
        }
    }

    private var rows: [LibraryRow] {
        let all = app.jobs.filter { $0.state == .done }.flatMap { job in
            job.finished.map { item in
                LibraryRow(id: "\(job.id)-\(item.filepath)", title: Self.displayName(item), file: URL(filePath: item.filepath),
                           format: (item.ext ?? "").uppercased(), badge: item.badge ?? "", date: job.finishedAt ?? job.createdAt,
                           folder: URL(filePath: job.request.destinationFolder).lastPathComponent,
                           source: job.request.url.absoluteString, jobID: job.id)
            }
        }
        let filtered = search.isEmpty ? all : all.filter { $0.title.localizedCaseInsensitiveContains(search) || $0.folder.localizedCaseInsensitiveContains(search) }
        return filtered.sorted(using: sort)
    }

    /// "243 - Artist - Title.m4a" → "Artist - Title": the file name carries the artist
    /// that the title alone lacks.
    static func displayName(_ item: FinishedItem) -> String {
        var name = URL(filePath: item.filepath).deletingPathExtension().lastPathComponent
        if let range = name.range(of: #"^\d+ - "#, options: .regularExpression) { name.removeSubrange(range) }
        return name.isEmpty ? item.title : name
    }

    private var trashTitle: String {
        trashRequest.count == 1 ? "Move “\(trashRequest[0].title)” to the Trash?" : "Move \(trashRequest.count) files to the Trash?"
    }

    private func reveal(_ ids: Set<LibraryRow.ID>) {
        let files = rows.filter { ids.contains($0.id) }.map(\.file)
        if !files.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(files) }
    }
}

/// Subscriptions arrive with the "Should" items (SPEC §15, M8).
struct SubscriptionsView: View {
    var body: some View {
        ContentUnavailableView("Subscriptions are coming",
                               systemImage: "arrow.triangle.2.circlepath",
                               description: Text("Soon a channel archive can keep itself up to date. For now, download the channel again: only new uploads arrive."))
    }
}
