import AppKit
import CoreGraphics

// Generates the 1024 pt master app icon used by the asset catalog.
// Run with: swift Scripts/generate_app_icon.swift
let size = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let context = CGContext(
    data: nil,
    width: size,
    height: size,
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else { fatalError("Unable to create bitmap context") }

let rect = CGRect(x: 0, y: 0, width: size, height: size)
let cornerRadius: CGFloat = 230

// Work in top-left origin coordinates for predictable composition.
context.translateBy(x: 0, y: CGFloat(size))
context.scaleBy(x: 1, y: -1)

let rounded = CGPath(roundedRect: rect.insetBy(dx: 4, dy: 4), cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
context.addPath(rounded)
context.clip()

// Background gradient.
let backgroundColors = [
    CGColor(red: 0.075, green: 0.145, blue: 0.155, alpha: 1),
    CGColor(red: 0.028, green: 0.032, blue: 0.060, alpha: 1),
    CGColor(red: 0.012, green: 0.012, blue: 0.020, alpha: 1)
] as CFArray
if let gradient = CGGradient(colorsSpace: colorSpace, colors: backgroundColors, locations: [0, 0.52, 1]) {
    context.drawLinearGradient(
        gradient,
        start: CGPoint(x: 160, y: 930),
        end: CGPoint(x: 860, y: 80),
        options: []
    )
}

// Aurora wash behind the island.
let auroraColors = [
    CGColor(red: 0.24, green: 0.96, blue: 0.76, alpha: 0.48),
    CGColor(red: 0.34, green: 0.42, blue: 1.0, alpha: 0.22),
    CGColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0)
] as CFArray
if let aurora = CGGradient(colorsSpace: colorSpace, colors: auroraColors, locations: [0, 0.55, 1]) {
    context.drawRadialGradient(
        aurora,
        startCenter: CGPoint(x: 470, y: 770),
        startRadius: 0,
        endCenter: CGPoint(x: 512, y: 610),
        endRadius: 470,
        options: [.drawsAfterEndLocation]
    )
}

// Soft bloom behind the island.
context.saveGState()
context.setShadow(offset: .zero, blur: 80, color: CGColor(red: 0.35, green: 0.94, blue: 0.78, alpha: 0.36))
let bloom = CGPath(roundedRect: CGRect(x: 230, y: 250, width: 564, height: 520), cornerWidth: 180, cornerHeight: 180, transform: nil)
context.addPath(bloom)
context.setFillColor(CGColor(red: 0.12, green: 0.72, blue: 0.58, alpha: 0.55))
context.fillPath()
context.restoreGState()

// Signature island silhouette: narrow neck, flared shoulders, rounded bottom.
let island = CGMutablePath()
let neckLeft: CGFloat = 364
let neckRight: CGFloat = 660
let shoulderLeft: CGFloat = 156
let shoulderRight: CGFloat = 868
let topY: CGFloat = 206
let flareY: CGFloat = 416
let bottomY: CGFloat = 824
let bottomRadius: CGFloat = 118
let topRadius: CGFloat = 34

island.move(to: CGPoint(x: neckLeft + topRadius, y: topY))
island.addLine(to: CGPoint(x: neckRight - topRadius, y: topY))
island.addQuadCurve(
    to: CGPoint(x: neckRight, y: topY + topRadius),
    control: CGPoint(x: neckRight, y: topY)
)
island.addCurve(
    to: CGPoint(x: shoulderRight, y: flareY),
    control1: CGPoint(x: neckRight, y: topY + 150),
    control2: CGPoint(x: shoulderRight, y: flareY - 90)
)
island.addLine(to: CGPoint(x: shoulderRight, y: bottomY - bottomRadius))
island.addQuadCurve(
    to: CGPoint(x: shoulderRight - bottomRadius, y: bottomY),
    control: CGPoint(x: shoulderRight, y: bottomY)
)
island.addLine(to: CGPoint(x: shoulderLeft + bottomRadius, y: bottomY))
island.addQuadCurve(
    to: CGPoint(x: shoulderLeft, y: bottomY - bottomRadius),
    control: CGPoint(x: shoulderLeft, y: bottomY)
)
island.addLine(to: CGPoint(x: shoulderLeft, y: flareY))
island.addCurve(
    to: CGPoint(x: neckLeft, y: topY + topRadius),
    control1: CGPoint(x: shoulderLeft, y: flareY - 90),
    control2: CGPoint(x: neckLeft, y: topY + 150)
)
island.addQuadCurve(
    to: CGPoint(x: neckLeft + topRadius, y: topY),
    control: CGPoint(x: neckLeft, y: topY)
)
island.closeSubpath()

// Island fill with a subtle vertical gradient.
context.saveGState()
context.addPath(island)
context.clip()
let islandColors = [
    CGColor(red: 0.055, green: 0.065, blue: 0.080, alpha: 1),
    CGColor(red: 0.008, green: 0.008, blue: 0.014, alpha: 1)
] as CFArray
if let islandGradient = CGGradient(colorsSpace: colorSpace, colors: islandColors, locations: [0, 1]) {
    context.drawLinearGradient(
        islandGradient,
        start: CGPoint(x: 512, y: 824),
        end: CGPoint(x: 512, y: 206),
        options: []
    )
}
context.restoreGState()

// Specular inner stroke.
context.saveGState()
context.addPath(island)
context.setLineWidth(3)
context.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.20))
context.strokePath()
context.restoreGState()

// Metric bars: CPU, GPU, memory.
let bars: [(x: CGFloat, height: CGFloat, color: CGColor)] = [
    (314, 118, CGColor(red: 0.40, green: 0.94, blue: 0.76, alpha: 1)),
    (472, 182, CGColor(red: 0.57, green: 0.66, blue: 1.0, alpha: 1)),
    (630, 146, CGColor(red: 1.0, green: 0.76, blue: 0.52, alpha: 1))
]
for bar in bars {
    let barRect = CGRect(x: bar.x, y: 690 - bar.height, width: 58, height: bar.height)
    let barPath = CGPath(roundedRect: barRect, cornerWidth: 29, cornerHeight: 29, transform: nil)
    context.saveGState()
    context.setShadow(offset: .zero, blur: 30, color: bar.color.copy(alpha: 0.55))
    context.addPath(barPath)
    context.setFillColor(bar.color)
    context.fillPath()
    context.restoreGState()
}

// Waveform at the bottom of the island.
let waveHeights: [CGFloat] = [26, 48, 34, 64, 38, 56, 24]
let waveStartX: CGFloat = 352
let waveGap: CGFloat = 30
for (index, height) in waveHeights.enumerated() {
    let x = waveStartX + CGFloat(index) * waveGap
    let bar = CGRect(x: x, y: 780 - height, width: 13, height: height)
    let path = CGPath(roundedRect: bar, cornerWidth: 6.5, cornerHeight: 6.5, transform: nil)
    context.addPath(path)
    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: index == 3 ? 0.82 : 0.42))
    context.fillPath()
}

// Outer rim.
context.resetClip()
let rim = CGPath(roundedRect: rect.insetBy(dx: 6, dy: 6), cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
context.addPath(rim)
context.setLineWidth(4)
context.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
context.strokePath()

guard let image = context.makeImage() else { fatalError("Unable to render image") }
let bitmap = NSBitmapImageRep(cgImage: image)
guard let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("Unable to encode PNG") }
let output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("PrettyNotch/Resources/Assets.xcassets/AppIcon.appiconset/icon_1024.png")
try png.write(to: output)
print("Wrote \(output.path)")
