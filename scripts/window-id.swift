// Prints the window number of the largest on-screen window owned by the app named in argv[1].
import CoreGraphics
import Foundation
let name = CommandLine.arguments.dropFirst().first ?? ""
let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
var best: (Int, Double)?
for w in list where (w[kCGWindowOwnerName as String] as? String) == name {
    let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
    let area = (b["Width"] ?? 0) * (b["Height"] ?? 0)
    if let n = w[kCGWindowNumber as String] as? Int, area > (best?.1 ?? 0) { best = (n, area) }
}
guard let id = best?.0 else { FileHandle.standardError.write(Data("no window\n".utf8)); exit(1) }
print(id)
