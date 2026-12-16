// Draws the 1024 px app icon: a cream speech bubble on warm beige, with an
// orange play mark, 上好 in dark brown, two rows of caption lines and a
// CC badge.
// Usage: swift ios/scripts/make_icon.swift <output.png>
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.png"

func rgb(_ hex: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}
let background = rgb(0xE8DCCB)
let bubble = rgb(0xF8F4EC)
let brown = rgb(0x4A3428)
let orange = rgb(0xC97850)
let lineColor = rgb(0xBFA997)

// No alpha channel: App Store icons must be opaque.
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
// Work in top-left coordinates, like the design.
ctx.translateBy(x: 0, y: size)
ctx.scaleBy(x: 1, y: -1)

ctx.setFillColor(background)
ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

// Bubble with its tail, bottom left.
ctx.setFillColor(bubble)
ctx.addPath(CGPath(roundedRect: CGRect(x: 158, y: 262, width: 708, height: 498), cornerWidth: 72, cornerHeight: 72, transform: nil))
ctx.fillPath()
let tail = CGMutablePath()
tail.move(to: CGPoint(x: 268, y: 740))
tail.addLine(to: CGPoint(x: 268, y: 832))
tail.addQuadCurve(to: CGPoint(x: 298, y: 846), control: CGPoint(x: 272, y: 862))
tail.addLine(to: CGPoint(x: 392, y: 740))
tail.closeSubpath()
ctx.addPath(tail)
ctx.fillPath()

// Play mark, with softened corners.
ctx.setFillColor(orange)
ctx.setStrokeColor(orange)
ctx.setLineWidth(16)
ctx.setLineJoin(.round)
let play = CGMutablePath()
play.move(to: CGPoint(x: 258, y: 426))
play.addLine(to: CGPoint(x: 258, y: 518))
play.addLine(to: CGPoint(x: 336, y: 472))
play.closeSubpath()
ctx.addPath(play)
ctx.drawPath(using: .fillStroke)

// Caption lines.
ctx.setFillColor(lineColor)
for r in [CGRect(x: 383, y: 607, width: 392, height: 23),
          CGRect(x: 383, y: 659, width: 146, height: 23),
          CGRect(x: 560, y: 659, width: 107, height: 23)] {
    ctx.addPath(CGPath(roundedRect: r, cornerWidth: 11.5, cornerHeight: 11.5, transform: nil))
    ctx.fillPath()
}

// CC badge.
ctx.setFillColor(brown)
ctx.addPath(CGPath(roundedRect: CGRect(x: 718, y: 198, width: 188, height: 128), cornerWidth: 30, cornerHeight: 30, transform: nil))
ctx.fillPath()

/// Draws text centred on `center` (top-left coordinates).
func draw(_ string: String, font: NSFont, color: CGColor, center: CGPoint, kern: CGFloat = 0, embolden: CGFloat = 0) {
    var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(cgColor: color)!, .kern: kern]
    if embolden > 0 {
        // Fill plus a same-colour outline, as a percentage of the font size.
        attrs[.strokeWidth] = -embolden
        attrs[.strokeColor] = NSColor(cgColor: color)!
    }
    let text = NSAttributedString(string: string, attributes: attrs)
    let line = CTLineCreateWithAttributedString(text)
    let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    ctx.saveGState()
    // Text draws in bottom-left coordinates; flip back locally.
    ctx.translateBy(x: center.x - bounds.midX, y: center.y + bounds.midY)
    ctx.scaleBy(x: 1, y: -1)
    ctx.textPosition = .zero
    ctx.setLineJoin(.round)
    ctx.setLineCap(.round)
    CTLineDraw(line, ctx)
    ctx.restoreGState()
}

// jf open 粉圓 (the web app's bundled rounded typeface), for the rounded
// stroke ends of the design; PingFang if it cannot be loaded. Core Text
// cannot read .woff2, so unpack it first:
//   venv311/bin/python -c "from fontTools.ttLib import TTFont; f=TTFont('editor/app/fonts/jf-openhuninn-2.1.woff2'); f.flavor=None; f.save('ios/build/jf-openhuninn-2.1.ttf')"
let huninnURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../build/jf-openhuninn-2.1.ttf").standardized
var hanFont = NSFont(name: "PingFangTC-Semibold", size: 200) ?? NSFont.boldSystemFont(ofSize: 200)
if let descriptors = CTFontManagerCreateFontDescriptorsFromURL(huninnURL as CFURL) as? [CTFontDescriptor],
   let first = descriptors.first {
    hanFont = CTFontCreateWithFontDescriptor(first, 200, nil) as NSFont
} else {
    print("note: could not load jf open huninn, using PingFang")
}
draw("上好", font: hanFont, color: brown, center: CGPoint(x: 578, y: 470), kern: 12, embolden: 4)
let ccFont = NSFont.systemFont(ofSize: 92, weight: .bold)
draw("CC", font: ccFont, color: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), center: CGPoint(x: 812, y: 262))

let image = ctx.makeImage()!
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(dest, image, nil)
precondition(CGImageDestinationFinalize(dest))
print("wrote \(out)")
