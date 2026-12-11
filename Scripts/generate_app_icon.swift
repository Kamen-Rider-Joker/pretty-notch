import AppKit
import CoreGraphics
import CoreText

// Generates the 1024 pt master app icon.
//
// The mark is the initials of the name — PN — set in SF Rounded at its heaviest
// weight and then inflated, so the strokes end in full circles and the pair
// reads as two pieces of candy glass rather than typography. The bubble shapes
// are filled with one gradient (near-white top, mint middle, deep mint foot) so
// the glyph and its inflated outline never show a seam, and the whole mark sits
// on a graphite plate with a soft mint bloom behind it.
//
// Run with: swift Scripts/generate_app_icon.swift
// (or ./Scripts/generate_app_icons.sh to regenerate every required size)

let size = 1024
let supersample = 2
let pixels = size * supersample
let colorSpace = CGColorSpaceCreateDeviceRGB()

guard
    let bitmap = NSBitmapImageRep(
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
    ),
    let graphics = NSGraphicsContext(bitmapImageRep: bitmap)
else { fatalError("Unable to create bitmap") }

let context = graphics.cgContext
context.setAllowsAntialiasing(true)
context.setShouldAntialias(true)
context.interpolationQuality = .high
// Draw in a 1024 pt top-left coordinate space, supersampled.
context.translateBy(x: 0, y: CGFloat(pixels))
context.scaleBy(x: CGFloat(supersample), y: -CGFloat(supersample))

// MARK: - Helpers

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

func fill(_ path: CGPath, _ color: CGColor) {
    context.beginPath()
    context.addPath(path)
    context.setFillColor(color)
    context.fillPath()
}

func stroke(_ path: CGPath, _ color: CGColor, _ width: CGFloat) {
    context.beginPath()
    context.addPath(path)
    context.setLineWidth(width)
    context.setStrokeColor(color)
    context.strokePath()
}

func clip(to path: CGPath) {
    context.beginPath()
    context.addPath(path)
    context.clip()
}

/// A glass edge is lit, not outlined: a rim painted as a stroke inside a
/// transparency layer, then masked by a gradient so the light falls away. Used
/// for the bright top edge and for the shade that pools at the foot.
func edgeLight(
    _ path: CGPath,
    rect: CGRect,
    width: CGFloat,
    tint: CGColor,
    fromTop: Bool,
    fade: CGFloat
) {
    context.saveGState()
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    clip(to: path)
    context.beginPath()
    context.addPath(path)
    context.setLineWidth(width)
    context.setStrokeColor(tint)
    context.strokePath()
    // Keep only what the gradient keeps.
    context.setBlendMode(.destinationIn)
    let start = CGPoint(x: rect.midX, y: fromTop ? rect.minY : rect.maxY)
    let end = CGPoint(
        x: rect.midX,
        y: fromTop ? rect.minY + rect.height * fade : rect.maxY - rect.height * fade
    )
    context.drawLinearGradient(
        gradient([color(0x000000, 1), color(0x000000, 0)], [0, 1]),
        start: start,
        end: end,
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    context.setBlendMode(.normal)
    context.endTransparencyLayer()
    context.restoreGState()
}

/// Turns a string into one path, in the font's own y-up coordinates.
func glyphPath(_ text: String, font: NSFont, tracking: CGFloat) -> CGPath {
    let ctFont = CTFontCreateWithFontDescriptor(font.fontDescriptor as CTFontDescriptor, font.pointSize, nil)
    let attributed = NSAttributedString(
        string: text,
        attributes: [.font: ctFont, .kern: tracking]
    )
    let line = CTLineCreateWithAttributedString(attributed)
    let combined = CGMutablePath()

    for run in CTLineGetGlyphRuns(line) as! [CTRun] {
        let attributes = CTRunGetAttributes(run)
        let key = Unmanaged.passUnretained(kCTFontAttributeName).toOpaque()
        guard let rawFont = CFDictionaryGetValue(attributes, key) else { continue }
        let runFont = unsafeBitCast(rawFont, to: CTFont.self)

        let count = CTRunGetGlyphCount(run)
        var glyphs = [CGGlyph](repeating: 0, count: count)
        var positions = [CGPoint](repeating: .zero, count: count)
        CTRunGetGlyphs(run, CFRangeMake(0, count), &glyphs)
        CTRunGetPositions(run, CFRangeMake(0, count), &positions)

        for index in 0..<count {
            guard let glyph = CTFontCreatePathForGlyph(runFont, glyphs[index], nil) else { continue }
            let offset = CGAffineTransform(
                translationX: positions[index].x,
                y: positions[index].y
            )
            combined.addPath(glyph, transform: offset)
        }
    }
    return combined
}

/// The rounded system face, which is what keeps the initials soft.
func roundedFont(_ pointSize: CGFloat, _ weight: NSFont.Weight) -> NSFont {
    let base = NSFont.systemFont(ofSize: pointSize, weight: weight)
    if let descriptor = base.fontDescriptor.withDesign(.rounded),
        let rounded = NSFont(descriptor: descriptor, size: pointSize)
    {
        return rounded
    }
    return base
}

// MARK: - Silhouette

// Apple's macOS icon grid: an 824 pt square with 185 pt corners, centred.
let plateRect = CGRect(x: 100, y: 100, width: 824, height: 824)
let plate = rounded(plateRect, 185)

let mint: UInt32 = 0x5FEBc0

// MARK: - Graphite glass plate

context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: 10), blur: 30, color: color(0x04060A, 0.30))
fill(plate, color(0x171A20))
context.restoreGState()

context.saveGState()
clip(to: plate)
context.drawLinearGradient(
    gradient([color(0x3C444F), color(0x1B1F27), color(0x090B0F)], [0, 0.55, 1]),
    start: CGPoint(x: 230, y: 120),
    end: CGPoint(x: 820, y: 920),
    // Extend past both ends: without these the corners beyond the gradient's
    // start and end planes are never painted, which left a dark crescent in the
    // top-left corner of the plate.
    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
)
// A pane of glass has a light sweep across it, a cool corner and a reflection
// along its lower edge; those three are what make the plate read as material
// rather than as a flat swatch.
context.setBlendMode(.plusLighter)
context.drawLinearGradient(
    gradient(
        [color(0xFFFFFF, 0.11), color(0xFFFFFF, 0.03), color(0xFFFFFF, 0)],
        [0, 0.45, 1]
    ),
    start: CGPoint(x: 170, y: 110),
    end: CGPoint(x: 760, y: 700),
    options: []
)
context.drawRadialGradient(
    gradient([color(mint, 0.12), color(mint, 0)], [0, 1]),
    startCenter: CGPoint(x: 512, y: 470),
    startRadius: 0,
    endCenter: CGPoint(x: 512, y: 470),
    endRadius: 440,
    options: []
)
context.drawRadialGradient(
    gradient([color(mint, 0.10), color(mint, 0)], [0, 1]),
    startCenter: CGPoint(x: 512, y: 900),
    startRadius: 0,
    endCenter: CGPoint(x: 512, y: 900),
    endRadius: 360,
    options: []
)
context.setBlendMode(.normal)
context.restoreGState()

// Lit rim on the top and sides, shade pooling at the foot — no black outline.
edgeLight(plate, rect: plateRect, width: 4.0, tint: color(0xFFFFFF, 0.90), fromTop: true, fade: 0.72)
edgeLight(plate, rect: plateRect, width: 12, tint: color(0x000000, 0.32), fromTop: false, fade: 0.42)
stroke(plate, color(0x0F1723, 0.10), 1.0)

// MARK: - Bubble monogram

let font = roundedFont(700, .black)
let outline = glyphPath("PN", font: font, tracking: -10)
let sourceBounds = outline.boundingBoxOfPath
let fit: CGFloat = 510
let scale = fit / max(sourceBounds.width, sourceBounds.height)
// Glyph outlines are y-up; this maps them upright into the y-down canvas.
var placement = CGAffineTransform(
    a: scale, b: 0, c: 0, d: -scale,
    tx: 512 - sourceBounds.midX * scale,
    ty: 512 + sourceBounds.midY * scale
)
let glyphs = outline.copy(using: &placement) ?? outline

// Inflating the outline is what turns the letterforms into bubbles: every
// stroke grows an even amount and every corner rounds off.
let inflate: CGFloat = 14
let bubbles = glyphs.copy(
    strokingWithWidth: inflate,
    lineCap: .round,
    lineJoin: .round,
    miterLimit: 10
)
let markBounds = glyphs.boundingBoxOfPath
let shapes = [glyphs, bubbles]

// Mint bloom behind the mark, plus a dark contact shadow so the glass separates
// from the plate.
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: 14), blur: 26, color: color(0x000000, 0.40))
fill(glyphs, color(0x9CF2D6))
fill(bubbles, color(0x9CF2D6))
context.restoreGState()

context.saveGState()
context.setShadow(offset: .zero, blur: 58, color: color(mint, 0.32))
fill(glyphs, color(0xBDFFE6, 0.9))
fill(bubbles, color(0xBDFFE6, 0.9))
context.restoreGState()

// Everything inside the lettering is painted through a transparency layer: the
// two shapes are filled first, then the glass layers are applied with
// .sourceAtop, which lands them on the letterform alone — no seams where the
// glyph and its inflated outline overlap, and no clipping path to maintain.
let top = markBounds.minY - inflate
let bottom = markBounds.maxY + inflate

context.beginTransparencyLayer(auxiliaryInfo: nil)
for shape in shapes {
    context.saveGState()
    clip(to: shape)
    context.drawLinearGradient(
        gradient(
            [color(0xF4FFF9), color(0xA9F2D8), color(0x5BD8AE), color(0x35BE93)],
            [0, 0.4, 0.75, 1]
        ),
        start: CGPoint(x: 512, y: top),
        end: CGPoint(x: 512, y: bottom),
        options: []
    )
    context.restoreGState()
}

context.setBlendMode(.sourceAtop)
// catch light along the top of every stroke
context.drawLinearGradient(
    gradient([color(0xFFFFFF, 0.60), color(0xFFFFFF, 0)], [0, 1]),
    start: CGPoint(x: 512, y: top),
    end: CGPoint(x: 512, y: top + (bottom - top) * 0.38),
    options: []
)
// one diagonal reflection sweeping across the lettering
context.drawLinearGradient(
    gradient([color(0xFFFFFF, 0.0), color(0xFFFFFF, 0.28), color(0xFFFFFF, 0.0)], [0, 0.5, 1]),
    start: CGPoint(x: markBounds.midX - 300, y: top - 60),
    end: CGPoint(x: markBounds.midX + 220, y: bottom + 60),
    options: []
)
// thick glass, shaded at the foot
context.drawLinearGradient(
    gradient([color(0x0B4A39, 0), color(0x0B4A39, 0.40)], [0.58, 1]),
    start: CGPoint(x: 512, y: top),
    end: CGPoint(x: 512, y: bottom),
    options: []
)
context.setBlendMode(.normal)
context.endTransparencyLayer()

// MARK: - Encode

guard let master = context.makeImage() else { fatalError("Unable to render icon") }

guard
    let scaled = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )
else { fatalError("Unable to create downsample context") }
scaled.interpolationQuality = .high
scaled.draw(master, in: CGRect(x: 0, y: 0, width: size, height: size))

guard let image = scaled.makeImage() else { fatalError("Unable to downsample icon") }
let rendered = NSBitmapImageRep(cgImage: image)
guard let png = rendered.representation(using: .png, properties: [:]) else {
    fatalError("Unable to encode PNG")
}

let output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("Sources/Resources/Assets.xcassets/AppIcon.appiconset/icon_1024.png")
try png.write(to: output)
print("Wrote \(output.path)")
