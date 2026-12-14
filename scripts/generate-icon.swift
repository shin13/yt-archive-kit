#!/usr/bin/env swift
// Path: scripts/generate-icon.swift
// Brief: Generate a polished macOS squircle AppIcon.icns with subtle depth, highlight rim, and crisp vector glyph.

import AppKit
import Foundation

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: generate-icon.swift <output-icns-path>\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]
let fm = FileManager.default
let tempDir = fm.temporaryDirectory.appendingPathComponent("ytk-icon-\(UUID().uuidString)", isDirectory: true)
let iconsetDir = tempDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
try fm.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: tempDir) }

let sizes: [(name: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

func renderIcon(pixels: Int) -> Data {
    let size = CGFloat(pixels)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fatalError("Unable to create bitmap rep")
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    let inset = size * 0.095
    let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let cornerRadius = rect.width * 0.228
    let roundedPath = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    let colorSpace = CGColorSpaceCreateDeviceRGB()

    // Soft ambient shadow for macOS icon grid polish
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -size * 0.018),
        blur: size * 0.04,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.28)
    )
    ctx.addPath(roundedPath)
    ctx.setFillColor(CGColor(red: 0.72, green: 0.10, blue: 0.16, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Rich crimson-to-ruby linear gradient fill
    ctx.saveGState()
    ctx.addPath(roundedPath)
    ctx.clip()
    let bgColors = [
        CGColor(red: 0.94, green: 0.20, blue: 0.25, alpha: 1.0),
        CGColor(red: 0.72, green: 0.09, blue: 0.16, alpha: 1.0),
        CGColor(red: 0.44, green: 0.05, blue: 0.11, alpha: 1.0),
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: rect.midX, y: rect.maxY),
            end: CGPoint(x: rect.midX, y: rect.minY),
            options: []
        )
    }

    // Subtle radial top sheen
    let sheenColors = [
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.18),
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.0),
    ] as CFArray
    if let sheen = CGGradient(colorsSpace: colorSpace, colors: sheenColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            sheen,
            startCenter: CGPoint(x: rect.midX, y: rect.maxY * 0.92),
            startRadius: 0,
            endCenter: CGPoint(x: rect.midX, y: rect.maxY * 0.85),
            endRadius: rect.width * 0.65,
            options: []
        )
    }
    ctx.restoreGState()

    // Inner specular border rim
    ctx.saveGState()
    let rimInset = max(size * 0.008, 0.5)
    let rimRect = rect.insetBy(dx: rimInset, dy: rimInset)
    let rimPath = CGPath(
        roundedRect: rimRect,
        cornerWidth: max(cornerRadius - rimInset, 1),
        cornerHeight: max(cornerRadius - rimInset, 1),
        transform: nil
    )
    ctx.addPath(rimPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
    ctx.setLineWidth(max(size * 0.014, 0.75))
    ctx.strokePath()
    ctx.restoreGState()

    // Crisp white download arrow + archive tray with soft drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -size * 0.015),
        blur: size * 0.03,
        color: CGColor(red: 0.20, green: 0.01, blue: 0.04, alpha: 0.40)
    )
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.98))
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(max(size * 0.072, 1.5))

    // Vertical shaft
    ctx.move(to: CGPoint(x: size * 0.50, y: size * 0.71))
    ctx.addLine(to: CGPoint(x: size * 0.50, y: size * 0.39))
    ctx.strokePath()

    // Arrowhead
    ctx.move(to: CGPoint(x: size * 0.35, y: size * 0.52))
    ctx.addLine(to: CGPoint(x: size * 0.50, y: size * 0.37))
    ctx.addLine(to: CGPoint(x: size * 0.65, y: size * 0.52))
    ctx.strokePath()

    // Archive tray base
    ctx.move(to: CGPoint(x: size * 0.29, y: size * 0.32))
    ctx.addLine(to: CGPoint(x: size * 0.29, y: size * 0.25))
    ctx.addLine(to: CGPoint(x: size * 0.71, y: size * 0.25))
    ctx.addLine(to: CGPoint(x: size * 0.71, y: size * 0.32))
    ctx.strokePath()
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for spec in sizes {
    let pngData = renderIcon(pixels: spec.pixels)
    try pngData.write(to: iconsetDir.appendingPathComponent(spec.name))
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetDir.path, "-o", outputPath]
try process.run()
process.waitUntilExit()
if process.terminationStatus != 0 {
    fputs("ERROR: iconutil failed with status \(process.terminationStatus)\n", stderr)
    exit(process.terminationStatus)
}
