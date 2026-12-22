import AppKit
import Foundation

guard CommandLine.arguments.count == 8,
      let x = Double(CommandLine.arguments[4]),
      let top = Double(CommandLine.arguments[5]),
      let width = Double(CommandLine.arguments[6]),
      let height = Double(CommandLine.arguments[7])
else {
    fputs(
        "Usage: CompareCrop.swift <reference.png> <implementation.png> <output.png> <x> <top> <width> <height>\n",
        stderr
    )
    exit(64)
}

guard let reference = NSImage(contentsOfFile: CommandLine.arguments[1]),
      let implementation = NSImage(contentsOfFile: CommandLine.arguments[2])
else {
    fputs("Could not load one or both input images.\n", stderr)
    exit(66)
}

let sourceRect = NSRect(
    x: x,
    y: 1_024 - top - height,
    width: width,
    height: height
)
let destinationSize = NSSize(width: width * 2, height: height)
let canvas = NSImage(size: destinationSize)
canvas.lockFocus()
NSColor.white.setFill()
NSRect(origin: .zero, size: destinationSize).fill()
reference.draw(
    in: NSRect(x: 0, y: 0, width: width, height: height),
    from: sourceRect,
    operation: .copy,
    fraction: 1
)
implementation.draw(
    in: NSRect(x: width, y: 0, width: width, height: height),
    from: sourceRect,
    operation: .copy,
    fraction: 1
)
canvas.unlockFocus()

guard let tiff = canvas.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: tiff),
      let png = bitmap.representation(using: .png, properties: [:])
else {
    fputs("Could not encode comparison image.\n", stderr)
    exit(74)
}

try png.write(to: URL(fileURLWithPath: CommandLine.arguments[3]), options: .atomic)
