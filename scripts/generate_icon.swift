import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output-iconset-dir>\n", stderr)
    exit(1)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

let specs: [(name: String, px: Int)] = [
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

func renderIcon(size: Int) -> Data? {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )
    guard let rep, let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    // Subtle macOS icon squircle backdrop
    let inset = s * 0.08
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let corner = s * 0.205
    let squircle = CGPath(roundedRect: cardRect, cornerWidth: corner, cornerHeight: corner, transform: nil)

    cg.saveGState()
    cg.addPath(squircle)
    cg.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        NSColor(calibratedRed: 0.95, green: 0.96, blue: 0.98, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.84, green: 0.88, blue: 0.94, alpha: 1.0).cgColor
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
        cg.drawLinearGradient(
            grad,
            start: CGPoint(x: s * 0.5, y: s),
            end: CGPoint(x: s * 0.5, y: 0),
            options: []
        )
    }
    cg.restoreGState()

    // Subtle inner rim
    cg.saveGState()
    cg.addPath(squircle)
    cg.setStrokeColor(NSColor.white.withAlphaComponent(0.7).cgColor)
    cg.setLineWidth(max(1.0, s * 0.015))
    cg.strokePath()
    cg.restoreGState()

    // Back stacked illustration sheet
    cg.saveGState()
    cg.translateBy(x: s * 0.54, y: s * 0.52)
    cg.rotate(by: -0.10)
    let backRect = CGRect(x: -s * 0.24, y: -s * 0.27, width: s * 0.48, height: s * 0.54)
    let backPath = CGPath(roundedRect: backRect, cornerWidth: s * 0.05, cornerHeight: s * 0.05, transform: nil)
    cg.setFillColor(NSColor(calibratedRed: 0.72, green: 0.78, blue: 0.87, alpha: 0.95).cgColor)
    cg.addPath(backPath)
    cg.fillPath()
    cg.restoreGState()

    // Front stacked illustration sheet (frosted glass card)
    cg.saveGState()
    cg.translateBy(x: s * 0.48, y: s * 0.49)
    cg.rotate(by: 0.03)
    let frontRect = CGRect(x: -s * 0.25, y: -s * 0.28, width: s * 0.50, height: s * 0.56)
    let frontPath = CGPath(roundedRect: frontRect, cornerWidth: s * 0.055, cornerHeight: s * 0.055, transform: nil)
    cg.setShadow(offset: CGSize(width: 0, height: -s * 0.02), blur: s * 0.05, color: NSColor.black.withAlphaComponent(0.18).cgColor)
    cg.setFillColor(NSColor.white.withAlphaComponent(0.96).cgColor)
    cg.addPath(frontPath)
    cg.fillPath()
    cg.setShadow(offset: .zero, blur: 0)

    // Minimal horizon artwork window inside front sheet
    let artRect = CGRect(x: -s * 0.195, y: -s * 0.13, width: s * 0.39, height: s * 0.34)
    let artPath = CGPath(roundedRect: artRect, cornerWidth: s * 0.03, cornerHeight: s * 0.03, transform: nil)
    cg.addPath(artPath)
    cg.clip()

    let skyColors = [
        NSColor(calibratedRed: 0.20, green: 0.42, blue: 0.76, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.56, green: 0.76, blue: 0.93, alpha: 1.0).cgColor
    ] as CFArray
    if let skyGrad = CGGradient(colorsSpace: colorSpace, colors: skyColors, locations: [0.0, 1.0]) {
        cg.drawLinearGradient(
            skyGrad,
            start: CGPoint(x: 0, y: artRect.maxY),
            end: CGPoint(x: 0, y: artRect.minY),
            options: []
        )
    }

    // Minimalist sun & hill silhouette
    cg.setFillColor(NSColor.white.withAlphaComponent(0.9).cgColor)
    cg.fillEllipse(in: CGRect(x: artRect.minX + s * 0.25, y: artRect.minY + s * 0.20, width: s * 0.07, height: s * 0.07))

    let hill = CGMutablePath()
    hill.move(to: CGPoint(x: artRect.minX, y: artRect.minY))
    hill.addLine(to: CGPoint(x: artRect.minX, y: artRect.minY + s * 0.10))
    hill.addQuadCurve(
        to: CGPoint(x: artRect.maxX, y: artRect.minY + s * 0.12),
        control: CGPoint(x: artRect.midX, y: artRect.minY + s * 0.20)
    )
    hill.addLine(to: CGPoint(x: artRect.maxX, y: artRect.minY))
    hill.closeSubpath()
    cg.setFillColor(NSColor(calibratedRed: 0.11, green: 0.22, blue: 0.42, alpha: 0.85).cgColor)
    cg.addPath(hill)
    cg.fillPath()
    cg.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for spec in specs {
    if let data = renderIcon(size: spec.px) {
        let fileURL = outputDir.appendingPathComponent(spec.name)
        try data.write(to: fileURL)
    }
}
