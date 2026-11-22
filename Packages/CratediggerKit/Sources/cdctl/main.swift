import CratediggerKit
import Foundation

// Developer CLI that drives the same engine as the app (used by smoke tests).
let arguments = Array(CommandLine.arguments.dropFirst())

if arguments.first == "--version" {
    print("cdctl \(AppInfo.kitVersion) (\(AppInfo.name))")
    exit(0)
}

FileHandle.standardError.write(Data("usage: cdctl --version\n".utf8))
exit(64)
