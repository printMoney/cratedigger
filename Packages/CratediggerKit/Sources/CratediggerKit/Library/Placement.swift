import Foundation

/// Gives finished files their final names. yt-dlp only ever sees unique working names
/// ("Song ~1A2B3C4D-dQw4w9WgXcQ.m4a"), so it can't take a file that was there before for its
/// own, and neither convert, re-tag nor delete it (M5 review: it did all three).
public enum Placement {
    /// The item, because two of one job can share a title: the end of its ID, which differs even
    /// where IDs are long and begin alike (archive.org, Mixcloud).
    static let itemPart = "-%(id.-32:)s"
    private static let media: Set<String> = ["m4a", "mp3", "opus", "ogg", "oga", "flac", "wav", "webm", "aac", "mka", "mp4", "mkv", "mov"]

    public static func marker(for id: UUID) -> String { " ~\(id.uuidString.prefix(8))" }

    /// The job's arguments with a working name. yt-dlp uses the last `-o`, so ours comes last,
    /// made from the user's own one if the extra arguments have one.
    public static func working(_ arguments: [String], job id: UUID) -> [String] {
        guard let end = arguments.lastIndex(of: "--"), let template = template(in: arguments[..<end]) else { return arguments }
        var result = arguments
        result.insert(contentsOf: ["-o", template.dropLast(FilenameTemplates.extensionPart.count) + marker(for: id) + itemPart + FilenameTemplates.extensionPart], at: end)
        return result
    }

    /// The last file name template that a marker fits into ("-o X", "-oX", "--output X", "--output=X").
    private static func template(in arguments: ArraySlice<String>) -> String? {
        var found: String?
        var previous = ""
        for argument in arguments {
            defer { previous = argument }
            var value: Substring
            if previous == "-o" || previous == "--output" {
                value = argument[...]
            } else if argument.hasPrefix("--output=") {
                value = argument.dropFirst("--output=".count)
            } else if argument.hasPrefix("-o"), argument.count > 2 {
                value = argument.dropFirst(2)
            } else {
                continue
            }
            if value.hasPrefix("default:") { value = value.dropFirst("default:".count) }
            // "chapter:…", "thumbnail:…": names of other files.
            if value.prefixMatch(of: /(?:chapter|subtitle|thumbnail|description|annotation|infojson|link|pl_\w+):/) != nil { continue }
            if value.hasSuffix(FilenameTemplates.extensionPart) { found = String(value) }
        }
        return found
    }

    /// Commands the user runs after a download (`--exec`) must see the real name: those jobs
    /// keep yt-dlp's own naming, except when a file is downloaded again.
    public static func applies(to request: JobRequest) -> Bool {
        if request.replaces != nil || request.fileName != nil { return true }
        guard let words = try? ShellQuote.split(request.options.extraArguments) else { return true }
        return !ShellQuote.runsCommands(words)
    }

    /// Moves a finished file (with its cover and subtitle files) to its final name: `name`, or
    /// what yt-dlp made of the template. A file that is already there is never touched, except
    /// `old`: that one is replaced on purpose, and goes to the Trash where there is one
    /// (`trashing`: tests leave the user's Trash alone). Returns the final path; a file without
    /// the marker stays where it is.
    static func place(_ file: String, marker: String, named name: String? = nil, replacing old: String? = nil, trashing: Bool = false, alternatives: (String) -> [String]) -> String {
        let manager = FileManager.default
        let url = URL(filePath: file)
        let folder = url.deletingLastPathComponent()
        let working = url.deletingPathExtension().lastPathComponent
        guard let mark = working.range(of: marker, options: .backwards), manager.fileExists(atPath: file) else { return file }
        // Names come back in another Unicode form from some volumes: compare composed ones.
        let prefix = (working + ".").precomposedStringWithCanonicalMapping
        let ours = ((try? manager.contentsOfDirectory(atPath: folder.path)) ?? [url.lastPathComponent])
            .filter { $0.precomposedStringWithCanonicalMapping.hasPrefix(prefix) }
        func suffix(_ name: String) -> String { String(name.precomposedStringWithCanonicalMapping.dropFirst(prefix.count - 1)) }
        let main = suffix(url.lastPathComponent)

        if let old, (old as NSString).pathExtension.lowercased() == url.pathExtension.lowercased(), manager.fileExists(atPath: old),
           replace(URL(filePath: old), with: url, trashing: trashing) {
            let target = URL(filePath: old)
            for name in ours where suffix(name) != main {
                move(folder.appending(path: name), to: target.deletingPathExtension().lastPathComponent, suffix(name), in: target.deletingLastPathComponent())
            }
            return old
        }
        let own = String(working[..<mark.lowerBound])
        let wanted = old.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension } ?? name ?? (own.isEmpty ? "Download" : own)
        let names = [wanted] + alternatives(folder.appending(path: wanted + main).path).map { wanted + $0 } + (2...99).map { "\(wanted) (\($0))" }
        for name in names {
            // Every one of our files must be free to take its name, pictures too.
            guard ours.allSatisfy({ !manager.fileExists(atPath: folder.appending(path: name + suffix($0)).path) }),
                  (try? manager.moveItem(at: url, to: folder.appending(path: name + main))) != nil else { continue }
            for other in ours where suffix(other) != main { move(folder.appending(path: other), to: name, suffix(other), in: folder) }
            return folder.appending(path: name + main).path
        }
        return file
    }

    private static func replace(_ old: URL, with new: URL, trashing: Bool) -> Bool {
        let manager = FileManager.default
        var inTrash: NSURL?
        if trashing, (try? manager.trashItem(at: old, resultingItemURL: &inTrash)) != nil {
            if (try? manager.moveItem(at: new, to: old)) != nil { return true }
            if let inTrash { try? manager.moveItem(at: inTrash as URL, to: old) } // as it was
            return false
        }
        return (try? manager.replaceItemAt(old, withItemAt: new, options: .usingNewMetadataOnly)) != nil
    }

    private static func move(_ file: URL, to name: String, _ suffix: String, in folder: URL) {
        for candidate in [name] + (2...99).map({ "\(name) (\($0))" }) {
            let target = folder.appending(path: candidate + suffix)
            if !FileManager.default.fileExists(atPath: target.path), (try? FileManager.default.moveItem(at: file, to: target)) != nil { return }
        }
    }

    /// Finished files that still have their working names (the app was killed in between).
    /// Only those the archive knows (`ids`) are complete.
    static func leftovers(in folder: String, marker: String, ids: Set<String>, nested: Bool) -> [(path: String, id: String)] {
        let manager = FileManager.default
        // Two IDs that look alike in a file name say nothing about it.
        let known = Dictionary(grouping: ids, by: key).compactMapValues { $0.count == 1 ? $0[0] : nil }
        var folders = [folder]
        if nested { folders += ((try? manager.contentsOfDirectory(atPath: folder)) ?? []).map { folder + "/" + $0 } }
        return folders.flatMap { folder in
            ((try? manager.contentsOfDirectory(atPath: folder)) ?? []).compactMap { name in
                let base = (name as NSString).deletingPathExtension
                guard media.contains((name as NSString).pathExtension.lowercased()), let mark = base.range(of: marker + "-", options: .backwards),
                      let id = known[key(String(base[mark.upperBound...]))] else { return nil }
                return (folder + "/" + name, id)
            }
        }
    }

    /// yt-dlp replaces some characters of an ID in file names, and the working name has its end.
    private static func key(_ id: String) -> String { String(id.suffix(32).filter { $0.isLetter || $0.isNumber }) }

    /// A conversion that was stopped leaves half a result next to its source, and yt-dlp would
    /// take that for the finished file (small review: a paused MP3 was delivered cut off). It
    /// deletes the source only after a conversion that worked. `outputs`: what this preset
    /// converts to, for disks that don't know when a file was made.
    static func removeUnfinishedConversions(in partial: URL, outputs: [String]) {
        let manager = FileManager.default
        let files = ((try? manager.subpathsOfDirectory(atPath: partial.path)) ?? []).filter { media.union(["avi", "flv", "3gp", "wma", "ts", "m4v", "aiff"]).contains(($0 as NSString).pathExtension.lowercased()) }
        for (_, group) in Dictionary(grouping: files, by: { ($0 as NSString).deletingPathExtension }) where group.count > 1 {
            func made(_ name: String) -> Date? { (try? manager.attributesOfItem(atPath: partial.appending(path: name).path))?[.creationDate] as? Date }
            let dates = group.map(made)
            let unfinished: [String] = if let oldest = dates.compactMap({ $0 }).min(), !dates.contains(nil), dates.count(where: { $0 == oldest }) == 1 {
                zip(group, dates).filter { $0.1 != oldest }.map(\.0)
            } else {
                group.filter { outputs.contains(($0 as NSString).pathExtension.lowercased()) }
            }
            for name in unfinished where unfinished.count < group.count { try? manager.removeItem(at: partial.appending(path: name)) }
        }
    }

    /// A copy to another disk that was cut off (its original is still among the partial
    /// files): yt-dlp would take it for complete.
    static func removeTornCopies(in folder: String, partial: URL, marker: String) {
        let manager = FileManager.default
        for name in (try? manager.subpathsOfDirectory(atPath: partial.path)) ?? [] where (name as NSString).lastPathComponent.contains(marker) {
            let copy = URL(filePath: folder, directoryHint: .isDirectory).appending(path: name)
            var isFolder: ObjCBool = false
            if manager.fileExists(atPath: copy.path, isDirectory: &isFolder), !isFolder.boolValue { try? manager.removeItem(at: copy) }
        }
    }
}
