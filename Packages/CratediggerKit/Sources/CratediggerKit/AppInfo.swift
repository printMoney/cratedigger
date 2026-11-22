import Foundation

/// Product identity. "Cratedigger" is a working name: rename it here (and in the
/// Xcode build settings PRODUCT_NAME / PRODUCT_BUNDLE_IDENTIFIER) and nowhere else.
public enum AppInfo {
    public static let name = "Cratedigger"
    public static let bundleIdentifier = "io.github.printmoney.cratedigger"
    public static let repositoryURL = URL(string: "https://github.com/printMoney/cratedigger")!

    /// Name of the per-folder archive file used by channel/playlist jobs.
    public static let archiveFileName = ".cratedigger-archive.txt"

    /// Version of the Kit, shown by `cdctl --version`.
    public static let kitVersion = "1.0.0"
}
