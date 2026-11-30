// Prints window IDs of on-screen windows owned by a process name, optionally of one process only.
// Used by screenshots.sh with `screencapture -l <id>` so only our own windows are captured.
//   swift scripts/winid.swift Cratedigger [pid]      → "<id> <layer> <w>x<h> <title>" per window
import CoreGraphics
import Foundation

let owner = CommandLine.arguments.dropFirst().first ?? "Cratedigger"
let pid = CommandLine.arguments.dropFirst(2).first.flatMap(Int.init)
let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { exit(1) }
for window in list where (window[kCGWindowOwnerName as String] as? String) == owner {
    if let pid, (window[kCGWindowOwnerPID as String] as? Int) != pid { continue }
    let id = window[kCGWindowNumber as String] as? Int ?? 0
    let layer = window[kCGWindowLayer as String] as? Int ?? 0
    let bounds = window[kCGWindowBounds as String] as? [String: Double] ?? [:]
    let title = window[kCGWindowName as String] as? String ?? ""
    print("\(id) \(layer) \(Int(bounds["Width"] ?? 0))x\(Int(bounds["Height"] ?? 0)) \(title)")
}
