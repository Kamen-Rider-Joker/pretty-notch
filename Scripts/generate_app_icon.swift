import AppKit
import CoreGraphics

// Generates the 1024 pt master app icon. The design is a light, squircle-like
// panel with a black notch tab, a live waveform, and the three metric colors.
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

func fill(_ path: CGPath, _ color: CGColor) {
    context.saveGState()
    context.addPath(path)
    context.setFillColor(color)
    context.fillPath()
    context.restoreGState()
}

func gradientStroke(_ path: CGPath, width: CGFloat, colors: [CGColor]) {
    context.saveGState()
    context.addPath(path)
    context.setLineWidth(width)
    context.replacePathWithStrokedPath()
    context.clip()
    context.drawLinearGradient(
        gradient(colors, [0, 1]),
        start: CGPoint(x: 256, y: 0),
        end: CGPoint(x: 768, y: 0),
        options: []
    )
    context.restoreGState()
}

func drawBars(rect: CGRect, heights: [CGFloat]) {
    let colors: [UInt32] = [0x35E0B1, 0x54D8C6, 0x8E90FF, 0xAEA4FF, 0xFFB46A]
    let width: CGFloat = 34
    let gap: CGFloat = 22
    let total = CGFloat(colors.count) * width + CGFloat(colors.count - 1) * gap
    var x = rect.midX - total / 2

    for index in colors.indices {
        let height = heights[index]
        let bar = CGRect(x: x, y: rect.midY - height / 2, width: width, height: height)
        context.saveGState()
        context.setShadow(offset: .zero, blur: 18, color: color(colors[index], 0.20))
        fill(rounded(bar, width / 2), color(colors[index]))
        context.restoreGState()
        x += width + gap
    }
}

// Icon silhouette: a 824 pt rounded square centered in the 1024 pt canvas.
let outer = rounded(CGRect(x: 100, y: 100, width: 824, height: 824), 185)

// A soft ambient shadow keeps the light icon from disappearing on a white
// Finder background without adding a hard border.
context.saveGState()
context.setShadow(
    offset: CGSize(width: 0, height: 12),
    blur: 34,
    color: color(0x0A1220, 0.22)
)
context.addPath(outer)
context.setFillColor(color(0xFFFFFF))
context.fillPath()
context.restoreGState()

context.saveGState()
context.addPath(outer)
context.clip()

context.drawLinearGradient(
    gradient([color(0xF8FAFD), color(0xE7EDF5), color(0xD4DEEA)], [0, 0.55, 1]),
    start: CGPoint(x: 180, y: 100),
    end: CGPoint(x: 860, y: 940),
    options: []
)

// Cool ambient wash at the top.
context.setBlendMode(.screen)
context.drawRadialGradient(
    gradient([color(0xBDEBFF, 0.50), color(0xBDEBFF, 0.0)], [0, 1]),
    startCenter: CGPoint(x: 512, y: 250),
    startRadius: 0,
    endCenter: CGPoint(x: 512, y: 250),
    endRadius: 500,
    options: []
)
context.setBlendMode(.normal)

// Soft top sheen.
context.drawLinearGradient(
    gradient([color(0xFFFFFF, 0.45), color(0xFFFFFF, 0.0)], [0, 1]),
    start: CGPoint(x: 512, y: 100),
    end: CGPoint(x: 512, y: 470),
    options: []
)
context.restoreGState()

// Outer rim.
context.saveGState()
context.addPath(outer)
context.setLineWidth(2.5)
context.setStrokeColor(color(0xFFFFFF, 0.85))
context.strokePath()
context.restoreGState()

// Foreground is clipped to the icon silhouette so the notch tab's shadow
// stays inside the icon instead of bleeding into the transparent margin.
context.saveGState()
context.addPath(outer)
context.clip()

let tab = CGRect(x: 256, y: 100, width: 512, height: 286)
let tabPath = notchTab(tab, radius: 92)
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: 18), blur: 48, color: color(0x000000, 0.24))
fill(tabPath, color(0x05070B))
context.restoreGState()
gradientStroke(
    tabPath,
    width: 3.5,
    colors: [color(0x35E0B1, 0.95), color(0x8E90FF, 0.90)]
)

// Inner seam highlight, matching the panel's flush top edge.
context.saveGState()
context.setLineWidth(2)
context.setStrokeColor(color(0xFFFFFF, 0.16))
context.move(to: CGPoint(x: tab.minX + 30, y: tab.minY + 2))
context.addLine(to: CGPoint(x: tab.maxX - 30, y: tab.minY + 2))
context.strokePath()
context.restoreGState()

drawBars(
    rect: CGRect(x: 320, y: 170, width: 384, height: 150),
    heights: [58, 98, 138, 82, 52]
)

// CPU, GPU, and memory readouts.
let metrics: [(x: CGFloat, hex: UInt32)] = [
    (408, 0x35E0B1),
    (512, 0x8E90FF),
    (616, 0xFFB46A),
]
for metric in metrics {
    let pill = CGRect(x: metric.x - 21, y: 508, width: 42, height: 136)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: 8), blur: 20, color: color(metric.hex, 0.22))
    fill(rounded(pill, 21), color(metric.hex, 0.96))
    context.restoreGState()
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
