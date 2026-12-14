#!/usr/bin/env swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output-icns-path>\n", stderr)
    exit(1)
}

let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
let sRGBColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

let icnsEntries: [(type: String, pixels: Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("icp6", 64),
    ("ic07", 128),
    ("ic08", 256),
    ("ic09", 512),
    ("ic10", 1024),
    ("ic11", 32),
    ("ic12", 64),
    ("ic13", 256),
    ("ic14", 512)
]

func renderIcon(pixelSize: Int) -> CGImage? {
    let size = CGFloat(pixelSize)
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

    guard let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: sRGBColorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        return nil
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // Squircle-like rounded rect matching macOS icon padding (~10% inset)
    let inset = size * 0.095
    let cardRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let cornerRadius = cardRect.width * 0.225
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Background gradient (deep indigo -> vibrant royal blue)
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    let gradColors = [
        CGColor(colorSpace: sRGBColorSpace, components: [0.14, 0.20, 0.56, 1.0])!,
        CGColor(colorSpace: sRGBColorSpace, components: [0.19, 0.44, 0.94, 1.0])!,
        CGColor(colorSpace: sRGBColorSpace, components: [0.30, 0.62, 0.99, 1.0])!
    ] as CFArray
    let locations: [CGFloat] = [0.0, 0.55, 1.0]
    if let gradient = CGGradient(colorsSpace: sRGBColorSpace, colors: gradColors, locations: locations) {
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: cardRect.minX, y: cardRect.minY),
            end: CGPoint(x: cardRect.maxX, y: cardRect.maxY),
            options: []
        )
    }
    ctx.restoreGState()

    // Subtle inner rim highlight
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.setStrokeColor(CGColor(colorSpace: sRGBColorSpace, components: [1, 1, 1, 0.25])!)
    ctx.setLineWidth(max(1.0, size * 0.012))
    ctx.strokePath()
    ctx.restoreGState()

    // Viewfinder corner brackets
    let vfInset = size * 0.245
    let vfRect = CGRect(x: vfInset, y: vfInset, width: size - vfInset * 2, height: size - vfInset * 2)
    let arm = vfRect.width * 0.26
    let strokeWidth = max(1.5, size * 0.052)

    ctx.saveGState()
    ctx.setStrokeColor(CGColor(colorSpace: sRGBColorSpace, components: [1, 1, 1, 0.96])!)
    ctx.setLineWidth(strokeWidth)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    // Top-left bracket
    ctx.move(to: CGPoint(x: vfRect.minX, y: vfRect.maxY - arm))
    ctx.addLine(to: CGPoint(x: vfRect.minX, y: vfRect.maxY))
    ctx.addLine(to: CGPoint(x: vfRect.minX + arm, y: vfRect.maxY))

    // Top-right bracket
    ctx.move(to: CGPoint(x: vfRect.maxX - arm, y: vfRect.maxY))
    ctx.addLine(to: CGPoint(x: vfRect.maxX, y: vfRect.maxY))
    ctx.addLine(to: CGPoint(x: vfRect.maxX, y: vfRect.maxY - arm))

    // Bottom-right bracket
    ctx.move(to: CGPoint(x: vfRect.maxX, y: vfRect.minY + arm))
    ctx.addLine(to: CGPoint(x: vfRect.maxX, y: vfRect.minY))
    ctx.addLine(to: CGPoint(x: vfRect.maxX - arm, y: vfRect.minY))

    // Bottom-left bracket
    ctx.move(to: CGPoint(x: vfRect.minX + arm, y: vfRect.minY))
    ctx.addLine(to: CGPoint(x: vfRect.minX, y: vfRect.minY))
    ctx.addLine(to: CGPoint(x: vfRect.minX, y: vfRect.minY + arm))

    ctx.strokePath()
    ctx.restoreGState()

    // Stylized recognized text bars inside viewfinder
    let barX = vfRect.minX + vfRect.width * 0.19
    let barHeight = max(1.5, size * 0.056)
    let barRadius = barHeight * 0.5
    let fullBarWidth = vfRect.width * 0.62

    let bars: [(yFraction: CGFloat, widthFraction: CGFloat, alpha: CGFloat)] = [
        (0.64, 1.0, 0.96),
        (0.47, 0.84, 0.88),
        (0.30, 0.62, 0.80)
    ]

    for bar in bars {
        let rect = CGRect(
            x: barX,
            y: vfRect.minY + vfRect.height * bar.yFraction - barHeight / 2,
            width: fullBarWidth * bar.widthFraction,
            height: barHeight
        )
        let barPath = CGPath(roundedRect: rect, cornerWidth: barRadius, cornerHeight: barRadius, transform: nil)
        ctx.setFillColor(CGColor(colorSpace: sRGBColorSpace, components: [1, 1, 1, bar.alpha])!)
        ctx.addPath(barPath)
        ctx.fillPath()
    }

    return ctx.makeImage()
}

func pngData(for image: CGImage) -> Data? {
    let mutableData = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
        mutableData,
        UTType.png.identifier as CFString,
        1,
        nil
    ) else {
        return nil
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        return nil
    }
    return mutableData as Data
}

func appendBigEndianUInt32(_ value: UInt32, to data: inout Data) {
    var bigEndian = value.bigEndian
    withUnsafeBytes(of: &bigEndian) { bytes in
        data.append(contentsOf: bytes)
    }
}

var pngCache: [Int: Data] = [:]
var chunksData = Data()

for entry in icnsEntries {
    let imageData: Data
    if let cached = pngCache[entry.pixels] {
        imageData = cached
    } else {
        guard let cgImage = renderIcon(pixelSize: entry.pixels),
              let encoded = pngData(for: cgImage) else {
            fputs("Failed to render PNG at \(entry.pixels)px\n", stderr)
            exit(1)
        }
        pngCache[entry.pixels] = encoded
        imageData = encoded
    }

    guard let typeData = entry.type.data(using: .ascii), typeData.count == 4 else {
        fputs("Invalid chunk type: \(entry.type)\n", stderr)
        exit(1)
    }

    chunksData.append(typeData)
    appendBigEndianUInt32(UInt32(8 + imageData.count), to: &chunksData)
    chunksData.append(imageData)
}

var icnsData = Data()
icnsData.append("icns".data(using: .ascii)!)
appendBigEndianUInt32(UInt32(8 + chunksData.count), to: &icnsData)
icnsData.append(chunksData)

try FileManager.default.createDirectory(
    at: outputURL.deletingLastPathComponent(),
    withIntermediateDirectories: true
)
try icnsData.write(to: outputURL, options: .atomic)

print("Generated app icon at \(outputURL.path)")
