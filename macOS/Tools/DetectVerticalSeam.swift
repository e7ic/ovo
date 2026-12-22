import AppKit
import Foundation
import ImageIO

guard CommandLine.arguments.count == 6,
      let minimumX = Int(CommandLine.arguments[2]),
      let maximumX = Int(CommandLine.arguments[3]),
      let minimumY = Int(CommandLine.arguments[4]),
      let maximumY = Int(CommandLine.arguments[5]),
      let source = CGImageSourceCreateWithURL(
          URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL,
          nil
      ),
      let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
else {
    fputs("Usage: DetectVerticalSeam.swift <image> <min-x> <max-x> <min-y> <max-y>\n", stderr)
    exit(64)
}

let bitmap = NSBitmapImageRep(cgImage: cgImage)

func luminance(x: Int, yFromTop: Int) -> Double {
    let y = yFromTop
    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(NSColorSpace.deviceRGB) else {
        return 255
    }
    let red = color.redComponent * 255 * 0.2126
    let green = color.greenComponent * 255 * 0.7152
    let blue = color.blueComponent * 255 * 0.0722
    return red + green + blue
}

let xRange = max(2, minimumX)..<min(bitmap.pixelsWide - 2, maximumX)
let yRange = max(0, minimumY)..<min(bitmap.pixelsHigh, maximumY)
var strongestX = 0
var strongestCount = 0

for x in xRange {
    var count = 0
    for y in yRange {
        let neighborAverage = (luminance(x: x - 2, yFromTop: y) + luminance(x: x + 2, yFromTop: y)) / 2
        if neighborAverage - luminance(x: x, yFromTop: y) > 8 {
            count += 1
        }
    }
    if count > strongestCount {
        strongestCount = count
        strongestX = x
    }
}

let inspectedHeight = max(1, yRange.count)
let continuity = Double(strongestCount) / Double(inspectedHeight)
let formattedContinuity = String(format: "%.1f%%", continuity * 100)
if continuity > 0.6 {
    print("FAIL vertical seam x=\(strongestX) continuity=\(formattedContinuity)")
    exit(1)
}

print("PASS strongest vertical edge continuity=\(formattedContinuity)")
