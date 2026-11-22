import Foundation

/// Entry point for the cover hook: `Cratedigger --cover --mode <auto|square> <jpg>...`.
/// yt-dlp calls it through `--exec before_dl:...`. It must always exit 0 so a bad
/// image never fails a download; problems are logged to stderr.
public enum CoverCLI {
    /// Runs the hook and returns the process exit status (always 0).
    public static func run(arguments: [String]) -> Int32 {
        0
    }
}
