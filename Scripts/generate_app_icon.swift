import AppKit
import CoreGraphics

// Generates the 1024 pt master app icon. The mark is deliberately abstract:
// a graphite panel and a single mint waveform, with no notch silhouette or
// metric readouts. Run with: swift Scripts/generate_app_icon.swift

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

// Icon silhouette: an 824 pt rounded square centered in the 1024 pt canvas.
let outer = rounded(CGRect(x: 100, y: 100, width: 824, height: 824), 185)

// A soft ambient shadow gives the dark panel a clean edge in light UIs.
context.saveGState()
context.setShadow(
    offset: CGSize(width: 0, height: 8),
    blur: 30,
    color: color(0x081019, 0.18)
)
context.addPath(outer)
context.setFillColor(color(0x24262B))
context.fillPath()
context.restoreGState()

context.saveGState()
context.addPath(outer)
context.clip()
context.drawLinearGradient(
    gradient([color(0x24262B), color(0x141519), color(0x08090B)], [0, 0.56, 1]),
    start: CGPoint(x: 160, y: 100),
    end: CGPoint(x: 860, y: 930),
    options: []
)
// A very low ambient sheen keeps the top edge from reading as flat black.
context.setBlendMode(.screen)
context.drawRadialGradient(
    gradient([color(0xFFFFFF, 0.08), color(0xFFFFFF, 0.0)], [0, 1]),
    startCenter: CGPoint(x: 512, y: 230),
    startRadius: 0,
    endCenter: CGPoint(x: 512, y: 230),
    endRadius: 520,
    options: []
)
context.setBlendMode(.normal)
context.restoreGState()

// A quiet rim keeps the icon visible on darker wallpapers and in the Dock.
context.saveGState()
context.addPath(outer)
context.setLineWidth(2.5)
context.setStrokeColor(color(0x8E949E, 0.30))
context.strokePath()
context.restoreGState()

// One centered mint waveform, with no container or extra decoration. All
// three bars share a baseline so the mark reads as one signal, not a cluster.
let barWidth: CGFloat = 64
let barGap: CGFloat = 34
let heights: [CGFloat] = [92, 152, 116]
let totalWidth = CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * barGap
let baseline: CGFloat = 588
var barX = 512 - totalWidth / 2

for height in heights {
    let bar = CGRect(x: barX, y: baseline - height, width: barWidth, height: height)
    context.addPath(rounded(bar, barWidth / 2))
    context.setFillColor(color(0x66F0C2))
    context.fillPath()
    barX += barWidth + barGap
}

guard let image = context.makeImage() else { fatalError("Unable to render image") }
let rendered = NSBitmapImageRep(cgImage: image)
guard let png = rendered.representation(using: .png, properties: [:]) else {
    fatalError("Unable to encode PNG")
}

let output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("PrettyNotch/Resources/Assets.xcassets/AppIcon.appiconset/icon_1024.png")
try png.write(to: output)
print("Wrote \(output.path)")
