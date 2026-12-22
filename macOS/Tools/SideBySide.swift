import AppKit
import Foundation

guard CommandLine.arguments.count == 4 else {
    fputs("Usage: SideBySide.swift <reference.png> <implementation.png> <output.png>\n", stderr)
    exit(64)
}

let referencePath = CommandLine.arguments[1]
let implementationPath = CommandLine.arguments[2]
let outputPath = CommandLine.arguments[3]

guard let reference = NSImage(contentsOfFile: referencePath),
      let implementation = NSImage(contentsOfFile: implementationPath)
else {
    fputs("Could not load one or both input images.\n", stderr)
    exit(66)
}

let viewport = NSSize(width: 1_536, height: 1_024)
let canvas = NSImage(size: NSSize(width: viewport.width * 2, height: viewport.height))
canvas.lockFocus()
NSColor.white.setFill()
NSRect(origin: .zero, size: canvas.size).fill()
reference.draw(in: NSRect(origin: .zero, size: viewport))
implementation.draw(
    in: NSRect(x: viewport.width, y: 0, width: viewport.width, height: viewport.height)
)
canvas.unlockFocus()

guard let tiff = canvas.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: tiff),
      let png = bitmap.representation(using: .png, properties: [:])
else {
    fputs("Could not encode comparison image.\n", stderr)
    exit(74)
}

try png.write(to: URL(fileURLWithPath: outputPath), options: .atomic)
