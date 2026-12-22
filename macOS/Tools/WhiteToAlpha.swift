import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count == 3 else {
    fputs("usage: WhiteToAlpha <input.png> <output.png>\n", stderr)
    exit(2)
}

let inputURL = URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL
let outputURL = URL(fileURLWithPath: CommandLine.arguments[2]) as CFURL

guard let source = CGImageSourceCreateWithURL(inputURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
else {
    fputs("unable to read input image\n", stderr)
    exit(3)
}

let width = image.width
let height = image.height
let bytesPerPixel = 4
let bytesPerRow = width * bytesPerPixel
var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)

guard let context = CGContext(
    data: &pixels,
    width: width,
    height: height,
    bitsPerComponent: 8,
    bytesPerRow: bytesPerRow,
    space: CGColorSpaceCreateDeviceRGB(),
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fputs("unable to create bitmap context\n", stderr)
    exit(4)
}

context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

var minX = width
var minY = height
var maxX = 0
var maxY = 0

for y in 0..<height {
    for x in 0..<width {
        let offset = y * bytesPerRow + x * bytesPerPixel
        let red = Double(pixels[offset])
        let green = Double(pixels[offset + 1])
        let blue = Double(pixels[offset + 2])
        let darkest = min(red, green, blue)
        let alpha = max(0, min(1, (252 - darkest) / 22))

        if alpha <= 0.001 {
            pixels[offset] = 0
            pixels[offset + 1] = 0
            pixels[offset + 2] = 0
            pixels[offset + 3] = 0
            continue
        }

        let backgroundContribution = (1 - alpha) * 255
        pixels[offset] = UInt8(max(0, min(255, red - backgroundContribution)))
        pixels[offset + 1] = UInt8(max(0, min(255, green - backgroundContribution)))
        pixels[offset + 2] = UInt8(max(0, min(255, blue - backgroundContribution)))
        pixels[offset + 3] = UInt8(alpha * 255)

        if alpha > 0.03 {
            minX = min(minX, x)
            minY = min(minY, y)
            maxX = max(maxX, x)
            maxY = max(maxY, y)
        }
    }
}

guard let processed = context.makeImage() else {
    fputs("unable to create processed image\n", stderr)
    exit(5)
}

let padding = 24
let cropRect: CGRect
if minX <= maxX, minY <= maxY {
    cropRect = CGRect(
        x: max(0, minX - padding),
        y: max(0, minY - padding),
        width: min(width - max(0, minX - padding), maxX - minX + 1 + padding * 2),
        height: min(height - max(0, minY - padding), maxY - minY + 1 + padding * 2)
    )
} else {
    cropRect = CGRect(x: 0, y: 0, width: width, height: height)
}

guard let cropped = processed.cropping(to: cropRect),
      let destination = CGImageDestinationCreateWithURL(
        outputURL,
        UTType.png.identifier as CFString,
        1,
        nil
      )
else {
    fputs("unable to create output image\n", stderr)
    exit(6)
}

CGImageDestinationAddImage(destination, cropped, nil)
guard CGImageDestinationFinalize(destination) else {
    fputs("unable to finalize output image\n", stderr)
    exit(7)
}
