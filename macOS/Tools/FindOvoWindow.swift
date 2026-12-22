import CoreGraphics
import Foundation

let windows = CGWindowListCopyWindowInfo(
    [.optionAll, .excludeDesktopElements],
    CGWindowID(0)
) as? [[String: Any]] ?? []

let candidates = windows.compactMap { window -> (id: Int, area: Double)? in
    let owner = (window[kCGWindowOwnerName as String] as? String ?? "").lowercased()
    guard owner == "ovo",
          let id = window[kCGWindowNumber as String] as? Int,
          let bounds = window[kCGWindowBounds as String] as? [String: Double]
    else {
        return nil
    }
    return (id, (bounds["Width"] ?? 0) * (bounds["Height"] ?? 0))
}

guard let window = candidates.max(by: { $0.area < $1.area }) else {
    fputs("OVO window not found\n", stderr)
    exit(1)
}

print(window.id)
