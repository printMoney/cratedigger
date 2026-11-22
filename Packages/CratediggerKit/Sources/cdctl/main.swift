import CratediggerKit
import Foundation

// Developer CLI that drives the same engine as the app (used by smoke tests).
let arguments = Array(CommandLine.arguments.dropFirst())
let usage = """
usage: cdctl --version
       cdctl cover [--mode auto|square|original] <image>…

"""

switch arguments.first {
case "--version":
    print("cdctl \(AppInfo.kitVersion) (\(AppInfo.name))")
    exit(0)
case "cover", "--cover":
    // "--cover" lets cdctl stand in for the app as yt-dlp's cover hook in smoke runs.
    exit(CoverCLI.run(arguments: Array(arguments.dropFirst())))
default:
    FileHandle.standardError.write(Data(usage.utf8))
    exit(64)
}
