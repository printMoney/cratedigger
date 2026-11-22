import CratediggerKit
import Foundation

// Developer CLI that drives the same engine as the app (used by smoke tests).
// Honors CRATEDIGGER_HOME, so test runs never touch the real folders.
let usage = """
usage: cdctl --version
       cdctl cover [--mode auto|square|original] <image>…
       cdctl tools install [--channel stable|nightly] [yt-dlp|ffmpeg|ffprobe|deno …]
       cdctl tools versions [--homebrew]
       cdctl tools updates [--force]
       cdctl tools sizes
       cdctl probe <link> [--format m4a|original|mp3|alac|flac|mp4|mkv]
       cdctl args <link> [--format …] [--max N] [--cover auto|square|original]
       cdctl download <link> [--format …] [--max N] [--cover …] [--homebrew]
       cdctl smoke [--only 1,2,…]          (needs CRATEDIGGER_HOME; see scripts/smoke.sh)

"""

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "--version":
    print("cdctl \(AppInfo.kitVersion) (\(AppInfo.name))")
case "cover", "--cover":
    // "--cover" lets cdctl stand in for the app as yt-dlp's cover hook in smoke runs.
    exit(CoverCLI.run(arguments: Array(arguments.dropFirst())))
case "tools":
    await toolsCommand(Array(arguments.dropFirst()))
case "probe":
    await probeCommand(Array(arguments.dropFirst()))
case "args":
    await argsCommand(Array(arguments.dropFirst()))
case "download":
    await downloadCommand(Array(arguments.dropFirst()))
case "smoke":
    await smokeCommand(Array(arguments.dropFirst()))
default:
    fail(usage, code: 64)
}
