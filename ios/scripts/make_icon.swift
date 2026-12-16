// Draws the 1024 px app icon in the style of 有影 (uiann): a bold geometric
// monogram on near-black, mustard yellow and cream, split by one diagonal cut.
// Here the monogram is 上: the yellow upright, a play mark as its short
// stroke, and a long base whose cream half reads as a caption bar.
// Usage: swift ios/scripts/make_icon.swift <output.png>
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.png"

func rgb(_ hex: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}
let yellow = rgb(0xF2C159)
let cream = rgb(0xF4F1EB)

// No alpha channel: App Store icons must be opaque.
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
// Work in top-left coordinates.
ctx.translateBy(x: 0, y: size)
ctx.scaleBy(x: 1, y: -1)

// Background: soft diagonal fade from charcoal to black, as in 有影.
let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                          colors: [rgb(0x2C2C2C), rgb(0x161616), rgb(0x060606)] as CFArray,
                          locations: [0, 0.45, 1])!
ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size, y: size), options: [])

// Shift the whole mark so it sits optically centred.
ctx.translateBy(x: 0, y: 30)

let stroke: CGFloat = 128
let corner: CGFloat = 30
let fillet: CGFloat = 44

// The upright and the base of 上.
let upright = CGRect(x: 370, y: 196, width: stroke, height: 576)
let base = CGRect(x: 196, y: 644, width: 632, height: stroke)
var glyph = CGPath(roundedRect: upright, cornerWidth: corner, cornerHeight: corner, transform: nil)
    .union(CGPath(roundedRect: base, cornerWidth: corner, cornerHeight: corner, transform: nil))
// Rounded inside corners where the upright meets the base.
for (cornerX, outward) in [(upright.minX, -1.0), (upright.maxX, 1.0)] as [(CGFloat, CGFloat)] {
    let x0 = outward < 0 ? cornerX - fillet : cornerX
    let square = CGPath(rect: CGRect(x: x0, y: base.minY - fillet, width: fillet, height: fillet), transform: nil)
    let circleCenter = CGPoint(x: cornerX + outward * fillet, y: base.minY - fillet)
    let circle = CGPath(ellipseIn: CGRect(x: circleCenter.x - fillet, y: circleCenter.y - fillet,
                                          width: fillet * 2, height: fillet * 2), transform: nil)
    glyph = glyph.union(square.subtracting(circle))
}

// One diagonal cut through the base, slanting like 有影's.
let cutTop = CGPoint(x: 612, y: base.minY), cutBottom = CGPoint(x: 556, y: base.maxY)
let slope = (cutBottom.x - cutTop.x) / (cutBottom.y - cutTop.y)
func cutX(_ y: CGFloat, offset: CGFloat) -> CGFloat { cutTop.x + slope * (y - cutTop.y) + offset }
let gap: CGFloat = 15  // half the gap width
func halfPlane(left: Bool) -> CGPath {
    let p = CGMutablePath()
    let edge = left ? -gap : gap
    let far: CGFloat = left ? -200 : size + 200
    p.move(to: CGPoint(x: cutX(-200, offset: edge), y: -200))
    p.addLine(to: CGPoint(x: cutX(size + 200, offset: edge), y: size + 200))
    p.addLine(to: CGPoint(x: far, y: size + 200))
    p.addLine(to: CGPoint(x: far, y: -200))
    p.closeSubpath()
    return p
}

ctx.setFillColor(yellow)
ctx.addPath(glyph.intersection(halfPlane(left: true)))
ctx.fillPath()
ctx.setFillColor(cream)
ctx.addPath(glyph.intersection(halfPlane(left: false)))
ctx.fillPath()

// Play mark as the short stroke of 上, with softened corners.
let play = CGMutablePath()
play.move(to: CGPoint(x: 566, y: 336))
play.addLine(to: CGPoint(x: 566, y: 500))
play.addLine(to: CGPoint(x: 708, y: 418))
play.closeSubpath()
ctx.setFillColor(yellow)
ctx.setStrokeColor(yellow)
ctx.setLineWidth(26)
ctx.setLineJoin(.round)
ctx.addPath(play)
ctx.drawPath(using: .fillStroke)

let image = ctx.makeImage()!
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(dest, image, nil)
precondition(CGImageDestinationFinalize(dest))
print("wrote \(out)")
