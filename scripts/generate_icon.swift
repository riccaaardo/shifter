#!/usr/bin/env swift
import AppKit
import CoreGraphics

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output.iconset>\n", stderr)
    exit(1)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

func renderIcon(pixelSize: Int) -> CGImage {
    let size = CGFloat(pixelSize)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // macOS Big Sur+ icon inset (~9.7% margin)
    let inset = size * 0.095
    let cardRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let cornerRadius = cardRect.width * 0.225

    // Subtle drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -size * 0.018),
        blur: size * 0.04,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.45)
    )
    let squircle = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    ctx.addPath(squircle)
    ctx.setFillColor(CGColor(red: 0.09, green: 0.11, blue: 0.18, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle for background gradient & internal elements
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    // Rich dark midnight-blue to slate gradient
    let bgColors = [
        CGColor(red: 0.15, green: 0.22, blue: 0.38, alpha: 1.0),
        CGColor(red: 0.08, green: 0.10, blue: 0.17, alpha: 1.0),
        CGColor(red: 0.05, green: 0.06, blue: 0.11, alpha: 1.0)
    ] as CFArray
    let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0])!
    ctx.drawLinearGradient(
        bgGrad,
        start: CGPoint(x: cardRect.midX, y: cardRect.maxY),
        end: CGPoint(x: cardRect.midX, y: cardRect.minY),
        options: []
    )

    // Back fanned photo cards (evoking "Shifter" fast gallery browsing)
    func drawBackCard(dx: CGFloat, angleDeg: CGFloat, alpha: CGFloat) {
        ctx.saveGState()
        let center = CGPoint(x: size * 0.5 + dx, y: size * 0.51)
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: angleDeg * .pi / 180.0)
        let w = size * 0.48
        let h = size * 0.39
        let rect = CGRect(x: -w / 2, y: -h / 2, width: w, height: h)
        let path = CGPath(roundedRect: rect, cornerWidth: size * 0.045, cornerHeight: size * 0.045, transform: nil)
        ctx.addPath(path)
        ctx.setFillColor(CGColor(red: 0.72, green: 0.80, blue: 0.96, alpha: alpha))
        ctx.fillPath()
        ctx.addPath(path)
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: alpha * 1.4))
        ctx.setLineWidth(max(1.0, size * 0.008))
        ctx.strokePath()
        ctx.restoreGState()
    }

    drawBackCard(dx: -size * 0.125, angleDeg: 9.0, alpha: 0.18)
    drawBackCard(dx: size * 0.125, angleDeg: -9.0, alpha: 0.18)

    // Foreground hero photo card
    let photoW = size * 0.56
    let photoH = size * 0.44
    let photoRect = CGRect(
        x: (size - photoW) / 2,
        y: (size - photoH) / 2 + size * 0.025,
        width: photoW,
        height: photoH
    )
    let photoRadius = size * 0.055
    let photoPath = CGPath(roundedRect: photoRect, cornerWidth: photoRadius, cornerHeight: photoRadius, transform: nil)

    // Hero card shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -size * 0.022),
        blur: size * 0.045,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.55)
    )
    ctx.addPath(photoPath)
    ctx.setFillColor(CGColor(red: 0.12, green: 0.15, blue: 0.24, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Photo artwork inside hero card
    ctx.saveGState()
    ctx.addPath(photoPath)
    ctx.clip()

    // Sky gradient (warm twilight cyan -> coral amber)
    let skyColors = [
        CGColor(red: 0.17, green: 0.45, blue: 0.88, alpha: 1.0),
        CGColor(red: 0.36, green: 0.64, blue: 0.96, alpha: 1.0),
        CGColor(red: 0.98, green: 0.62, blue: 0.44, alpha: 1.0)
    ] as CFArray
    let skyGrad = CGGradient(colorsSpace: colorSpace, colors: skyColors, locations: [0.0, 0.52, 1.0])!
    ctx.drawLinearGradient(
        skyGrad,
        start: CGPoint(x: photoRect.midX, y: photoRect.maxY),
        end: CGPoint(x: photoRect.midX, y: photoRect.minY),
        options: []
    )

    // Glowing sun
    let sunRadius = size * 0.056
    let sunCenter = CGPoint(x: photoRect.minX + photoRect.width * 0.72, y: photoRect.minY + photoRect.height * 0.68)
    let sunColors = [
        CGColor(red: 1.0, green: 0.96, blue: 0.76, alpha: 1.0),
        CGColor(red: 1.0, green: 0.80, blue: 0.45, alpha: 0.95)
    ] as CFArray
    let sunGrad = CGGradient(colorsSpace: colorSpace, colors: sunColors, locations: [0.0, 1.0])!
    ctx.drawRadialGradient(
        sunGrad,
        startCenter: sunCenter, startRadius: 0,
        endCenter: sunCenter, endRadius: sunRadius,
        options: []
    )

    // Distant mountain range
    let backMtn = CGMutablePath()
    backMtn.move(to: CGPoint(x: photoRect.minX - size * 0.02, y: photoRect.minY))
    backMtn.addLine(to: CGPoint(x: photoRect.minX + photoRect.width * 0.62, y: photoRect.minY + photoRect.height * 0.56))
    backMtn.addLine(to: CGPoint(x: photoRect.maxX + size * 0.02, y: photoRect.minY + photoRect.height * 0.18))
    backMtn.addLine(to: CGPoint(x: photoRect.maxX + size * 0.02, y: photoRect.minY))
    backMtn.closeSubpath()
    ctx.addPath(backMtn)
    ctx.setFillColor(CGColor(red: 0.18, green: 0.24, blue: 0.46, alpha: 0.90))
    ctx.fillPath()

    // Foreground mountain peak
    let frontMtn = CGMutablePath()
    frontMtn.move(to: CGPoint(x: photoRect.minX - size * 0.02, y: photoRect.minY))
    frontMtn.addLine(to: CGPoint(x: photoRect.minX + photoRect.width * 0.34, y: photoRect.minY + photoRect.height * 0.64))
    frontMtn.addLine(to: CGPoint(x: photoRect.minX + photoRect.width * 0.76, y: photoRect.minY))
    frontMtn.closeSubpath()
    ctx.addPath(frontMtn)
    ctx.setFillColor(CGColor(red: 0.10, green: 0.13, blue: 0.27, alpha: 1.0))
    ctx.fillPath()

    ctx.restoreGState()

    // Crisp white/glass photo frame border
    ctx.addPath(photoPath)
    ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.85))
    ctx.setLineWidth(max(1.2, size * 0.015))
    ctx.strokePath()

    // Bottom Windows-viewer inspired pill bar with left / play / right chevrons
    let barW = size * 0.42
    let barH = size * 0.095
    let barRect = CGRect(
        x: (size - barW) / 2,
        y: cardRect.minY + size * 0.08,
        width: barW,
        height: barH
    )
    let barPath = CGPath(roundedRect: barRect, cornerWidth: barH / 2, cornerHeight: barH / 2, transform: nil)
    ctx.addPath(barPath)
    ctx.setFillColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.14))
    ctx.fillPath()
    ctx.addPath(barPath)
    ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.22))
    ctx.setLineWidth(max(0.8, size * 0.006))
    ctx.strokePath()

    // Left chevron
    ctx.setStrokeColor(CGColor(red: 0.92, green: 0.96, blue: 1.0, alpha: 0.92))
    ctx.setLineWidth(max(1.2, size * 0.014))
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    let chevH = barH * 0.30
    let chevW = barH * 0.20
    let leftX = barRect.minX + barW * 0.23
    ctx.move(to: CGPoint(x: leftX + chevW, y: barRect.midY + chevH))
    ctx.addLine(to: CGPoint(x: leftX - chevW * 0.5, y: barRect.midY))
    ctx.addLine(to: CGPoint(x: leftX + chevW, y: barRect.midY - chevH))
    ctx.strokePath()

    // Right chevron
    let rightX = barRect.maxX - barW * 0.23
    ctx.move(to: CGPoint(x: rightX - chevW, y: barRect.midY + chevH))
    ctx.addLine(to: CGPoint(x: rightX + chevW * 0.5, y: barRect.midY))
    ctx.addLine(to: CGPoint(x: rightX - chevW, y: barRect.midY - chevH))
    ctx.strokePath()

    // Center accent dot
    let dotR = barH * 0.26
    let dotRect = CGRect(x: barRect.midX - dotR, y: barRect.midY - dotR, width: dotR * 2, height: dotR * 2)
    ctx.setFillColor(CGColor(red: 0.34, green: 0.67, blue: 1.0, alpha: 1.0))
    ctx.fillEllipse(in: dotRect)

    // Subtle top specular border on outer squircle
    ctx.addPath(squircle)
    ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.22))
    ctx.setLineWidth(max(1.0, size * 0.010))
    ctx.strokePath()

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
    let cg = renderIcon(pixelSize: px)
    let rep = NSBitmapImageRep(cgImage: cg)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        fputs("Failed to encode \(filename)\n", stderr)
        exit(1)
    }
    try data.write(to: outputDir.appendingPathComponent(filename))
}
