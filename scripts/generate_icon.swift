#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Generates Resources/AppIcon.icns following the Snapdex PRD specification:
// - Space gray vertical gradient (#1C1C1E -> #2C2C2E)
// - 15 deg tilted frosted magnifying glass with brushed silver rim and inner glow
// - 3 subtle horizontal index lines inside the lens
// - Sharp electric cyan (#00E5FF) & amber (#FF9F0A) lightning bolt (Snap)

let rootDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let resourcesDir = rootDir.appendingPathComponent("Resources", isDirectory: true)
let iconsetDir = resourcesDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
let icnsURL = resourcesDir.appendingPathComponent("AppIcon.icns")

try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

func renderIcon(pixelSize: Int) -> CGImage {
    let size = CGFloat(pixelSize)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fatalError("Unable to create CGContext")
    }

    // Flip to top-left origin for intuitive geometry
    ctx.translateBy(x: 0, y: size)
    ctx.scaleBy(x: 1, y: -1)

    let margin = size * 0.08
    let plateRect = CGRect(x: margin, y: margin, width: size - margin * 2, height: size - margin * 2)
    let cornerRadius = plateRect.width * 0.225
    let platePath = CGPath(roundedRect: plateRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: size * 0.025), blur: size * 0.04, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.45))
    ctx.addPath(platePath)
    ctx.setFillColor(CGColor(red: 0x1C / 255.0, green: 0x1C / 255.0, blue: 0x1E / 255.0, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Space gray vertical micro-gradient (#1C1C1E -> #2C2C2E)
    ctx.saveGState()
    ctx.addPath(platePath)
    ctx.clip()
    let bgColors = [
        CGColor(red: 0x1C / 255.0, green: 0x1C / 255.0, blue: 0x1E / 255.0, alpha: 1),
        CGColor(red: 0x2C / 255.0, green: 0x2C / 255.0, blue: 0x2E / 255.0, alpha: 1)
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0, 1]) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: size * 0.5, y: plateRect.minY),
            end: CGPoint(x: size * 0.5, y: plateRect.maxY),
            options: []
        )
    }
    ctx.restoreGState()

    // Subtle specular border on plate
    ctx.saveGState()
    ctx.addPath(platePath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.14))
    ctx.setLineWidth(max(1, size * 0.012))
    ctx.strokePath()
    ctx.restoreGState()

    // Magnifying glass rotated ~15 deg
    ctx.saveGState()
    ctx.translateBy(x: size * 0.47, y: size * 0.47)
    ctx.rotate(by: -15.0 * .pi / 180.0)

    let lensR = size * 0.22
    let lensRect = CGRect(x: -lensR, y: -lensR, width: lensR * 2, height: lensR * 2)
    let lensPath = CGPath(ellipseIn: lensRect, transform: nil)

    // Brushed silver handle
    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setLineWidth(max(2, size * 0.072))
    ctx.setStrokeColor(CGColor(red: 0.78, green: 0.80, blue: 0.84, alpha: 0.95))
    ctx.move(to: CGPoint(x: lensR * 0.72, y: lensR * 0.72))
    ctx.addLine(to: CGPoint(x: lensR * 1.48, y: lensR * 1.48))
    ctx.strokePath()
    ctx.restoreGState()

    // Frosted translucent lens body
    ctx.saveGState()
    ctx.addPath(lensPath)
    ctx.clip()

    let lensColors = [
        CGColor(red: 0x00 / 255.0, green: 0xE5 / 255.0, blue: 0xFF / 255.0, alpha: 0.18),
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.09),
        CGColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 0.35)
    ] as CFArray
    if let lensGrad = CGGradient(colorsSpace: colorSpace, colors: lensColors, locations: [0, 0.55, 1]) {
        ctx.drawRadialGradient(
            lensGrad,
            startCenter: CGPoint(x: -lensR * 0.2, y: -lensR * 0.2),
            startRadius: 0,
            endCenter: .zero,
            endRadius: lensR,
            options: [.drawsAfterEndLocation]
        )
    }

    // 3 subtle horizontal index lines inside the lens
    let lineYs: [CGFloat] = [-lensR * 0.36, 0, lensR * 0.36]
    for (idx, y) in lineYs.enumerated() {
        let halfW = lensR * (idx == 1 ? 0.68 : 0.52)
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.24))
        ctx.setLineWidth(max(1, size * 0.018))
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: -halfW, y: y))
        ctx.addLine(to: CGPoint(x: halfW, y: y))
        ctx.strokePath()
    }
    ctx.restoreGState()

    // Soft electric cyan inner glow + brushed silver rim
    ctx.saveGState()
    ctx.addPath(lensPath)
    ctx.setStrokeColor(CGColor(red: 0x00 / 255.0, green: 0xE5 / 255.0, blue: 0xFF / 255.0, alpha: 0.45))
    ctx.setLineWidth(max(1.5, size * 0.048))
    ctx.strokePath()

    ctx.addPath(lensPath)
    ctx.setStrokeColor(CGColor(red: 0.93, green: 0.95, blue: 0.98, alpha: 0.95))
    ctx.setLineWidth(max(1.2, size * 0.036))
    ctx.strokePath()
    ctx.restoreGState()

    // Sharp lightning bolt (Snap)
    let bolt = CGMutablePath()
    bolt.move(to: CGPoint(x: lensR * 0.14, y: -lensR * 0.62))
    bolt.addLine(to: CGPoint(x: -lensR * 0.28, y: lensR * 0.05))
    bolt.addLine(to: CGPoint(x: lensR * 0.04, y: lensR * 0.05))
    bolt.addLine(to: CGPoint(x: -lensR * 0.16, y: lensR * 0.64))
    bolt.addLine(to: CGPoint(x: lensR * 0.30, y: -lensR * 0.05))
    bolt.addLine(to: CGPoint(x: -lensR * 0.02, y: -lensR * 0.05))
    bolt.closeSubpath()

    ctx.saveGState()
    ctx.setShadow(
        offset: .zero,
        blur: size * 0.045,
        color: CGColor(red: 0x00 / 255.0, green: 0xE5 / 255.0, blue: 0xFF / 255.0, alpha: 0.75)
    )
    ctx.addPath(bolt)
    ctx.clip()
    let boltColors = [
        CGColor(red: 0x00 / 255.0, green: 0xE5 / 255.0, blue: 0xFF / 255.0, alpha: 1),
        CGColor(red: 0xFF / 255.0, green: 0x9F / 255.0, blue: 0x0A / 255.0, alpha: 0.92)
    ] as CFArray
    if let boltGrad = CGGradient(colorsSpace: colorSpace, colors: boltColors, locations: [0, 1]) {
        ctx.drawLinearGradient(
            boltGrad,
            start: CGPoint(x: 0, y: -lensR * 0.62),
            end: CGPoint(x: 0, y: lensR * 0.64),
            options: []
        )
    }
    ctx.restoreGState()

    ctx.restoreGState()
    return ctx.makeImage()!
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in specs {
    let cgImage = renderIcon(pixelSize: px)
    let rep = NSBitmapImageRep(cgImage: cgImage)
    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode \(filename)")
    }
    try pngData.write(to: iconsetDir.appendingPathComponent(filename))
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetDir.path, "-o", icnsURL.path]
try process.run()
process.waitUntilExit()
guard process.terminationStatus == 0 else {
    fatalError("iconutil failed with status \(process.terminationStatus)")
}

print("Generated AppIcon.icns at \(icnsURL.path)")
