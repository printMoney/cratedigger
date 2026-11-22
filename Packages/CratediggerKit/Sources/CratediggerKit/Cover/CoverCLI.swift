import Foundation

/// Entry point for the cover hook: `Cratedigger --cover --mode <auto|square|original> <image>…`
/// (also `cdctl cover …`). yt-dlp calls it through `--exec before_dl:…` after converting
/// the thumbnail to JPG and before embedding it (SPEC §9). It must always exit 0 so a bad
/// image never fails a download; problems are logged to stderr.
public enum CoverCLI {
    public static let usage = "usage: --cover [--mode auto|square|original] <image>…"

    /// Runs the hook and returns the process exit status (always 0).
    /// `arguments` are the words after `--cover`.
    public static func run(arguments: [String], log: (String) -> Void = CoverCLI.standardError) -> Int32 {
        var mode = CoverMode.auto
        var files: [String] = []
        var onlyFiles = false
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            index += 1
            if onlyFiles {
                files.append(argument)
            } else if argument == "--" {
                onlyFiles = true
            } else if argument == "--mode" || argument.hasPrefix("--mode=") {
                let value: String?
                if argument == "--mode" {
                    value = index < arguments.count ? arguments[index] : nil
                    index += 1
                } else {
                    value = String(argument.dropFirst("--mode=".count))
                }
                if let value, let parsed = CoverMode(rawValue: value) {
                    mode = parsed
                } else {
                    log("cover: unknown mode \(value.map { "\"\($0)\"" } ?? "(missing)"), using auto")
                }
            } else if argument == "--cover" {
                continue
            } else {
                files.append(argument)
            }
        }
        if files.isEmpty { log("cover: no image given (\(usage))") }
        for file in files {
            do {
                try CoverProcessor.process(fileAt: URL(filePath: file), mode: mode)
            } catch {
                log("cover: \(file): \(error)")
            }
        }
        return 0
    }

    public static func standardError(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}
