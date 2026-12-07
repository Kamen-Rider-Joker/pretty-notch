import AppKit
import CoreGraphics

// Generates the 1024 pt master app icon. The design is intentionally reduced:
// a pale, quiet panel, the black notch tab, and a single mint waveform. There
// are no readout pills, gradients inside the tab, or extra accents.
// Run with: swift Scripts/generate_app_icon.swift

let size = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()

guard
    let bitmap = NSBitmapImageRep(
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
    ),
    let graphics = NSGraphicsContext(bitmapImageRep: bitmap)
else { fatalError("Unable to create bitmap") }

let context = graphics.cgContext
context.setAllowsAntialiasing(true)
context.setShouldAntialias(true)
context.interpolationQuality = .high
context.translateBy(x: 0, y: CGFloat(size))
context.scaleBy(x: 1, y: -1)

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

func gradient(_ colors: [CGColor], _ locations: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: locations)!
}

func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func notchTab(_ rect: CGRect, radius: CGFloat) -> CGPath {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: rect.minX, y: rect.minY))
    path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
    path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius))
    path.addQuadCurve(
        to: CGPoint(x: rect.maxX - radius, y: rect.maxY),
        control: CGPoint(x: rect.maxX, y: rect.maxY)
    )
    path.addLine(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
    path.addQuadCurve(
        to: CGPoint(x: rect.minX, y: rect.maxY - radius),
        control: CGPoint(x: rect.minX, y: rect.maxY)
    )
    path.closeSubpath()
    return path
}

// Icon silhouette: an 824 pt rounded square centered in the 1024 pt canvas.
let outer = rounded(CGRect(x: 100, y: 100, width: 824, height: 824), 185)

// A soft ambient shadow lifts the pale panel off a white Finder background.
context.saveGState()
context.setShadow(
    offset: CGSize(width: 0, height: 10),
    blur: 34,
    color: color(0x081019, 0.22)
)
context.addPath(outer)
context.setFillColor(color(0xFCFCFD))
context.fillPath()
context.restoreGState()

context.saveGState()
context.addPath(outer)
context.clip()
context.drawLinearGradient(
    gradient([color(0xF7F9FC), color(0xE9EFF5), color(0xD3DEE9)], [0, 0.54, 1]),
    start: CGPoint(x: 170, y: 100),
    end: CGPoint(x: 860, y: 930),
    options: []
)
context.restoreGState()

// A cool-gray edge keeps the pale panel legible from 16 pt to 1024 pt.
context.saveGState()
context.addPath(outer)
context.setLineWidth(2.5)
context.setStrokeColor(color(0x9DACBC, 0.48))
context.strokePath()
context.restoreGState()

// The foreground is clipped to the icon silhouette so the tab's shadow stays
// inside the icon instead of bleeding into the transparent margin.
context.saveGState()
context.addPath(outer)
context.clip()

let tab = notchTab(CGRect(x: 256, y: 100, width: 512, height: 254), radius: 86)
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: 12), blur: 32, color: color(0x000000, 0.18))
context.addPath(tab)
context.setFillColor(color(0x000000))
context.fillPath()
context.restoreGState()

// One mint waveform, using the same accent as the CPU readout in the panel.
let mint = color(0x66F0C2)
let barWidth: CGFloat = 52
let barGap: CGFloat = 28
let heights: [CGFloat] = [72, 118, 88]
let totalWidth = CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * barGap
var barX = 512 - totalWidth / 2

for height in heights {
    let bar = CGRect(x: barX, y: 226 - height / 2, width: barWidth, height: height)
    context.addPath(rounded(bar, barWidth / 2))
    context.setFillColor(mint)
    context.fillPath()
    barX += barWidth + barGap
}

context.restoreGState()

guard let image = context.makeImage() else { fatalError("Unable to render image") }
let rendered = NSBitmapImageRep(cgImage: image)
guard let png = rendered.representation(using: .png, properties: [:]) else {
    fatalError("Unable to encode PNG")
}

let output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("PrettyNotch/Resources/Assets.xcassets/AppIcon.appiconset/icon_1024.png")
try png.write(to: output)
print("Wrote \(output.path)")
