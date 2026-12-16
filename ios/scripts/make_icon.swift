// Draws the 1024 px app icon: 上 built from an editing timeline. The upright is
// a yellow playhead, and the two horizontal strokes are caption lines: a short
// one above a long one, which is also how the oldest forms of 上 were written.
// Dark background and mango yellow, in the style of 有影 (uiann).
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

func pill(_ rect: CGRect, _ color: CGColor) {
    let r = min(rect.width, rect.height) / 2
    ctx.setFillColor(color)
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil))
    ctx.fillPath()
}

// The mark spans y 180...780; shift it so it sits optically centred.
ctx.translateBy(x: 0, y: 34)

let barHeight: CGFloat = 100
let base = CGRect(x: 150, y: 680, width: 724, height: barHeight)   // long caption: the base of 上
let short = CGRect(x: 474, y: 432, width: 270, height: barHeight)  // short caption: the short stroke
let playheadX: CGFloat = 412, playheadWidth: CGFloat = 50
let headCenterY: CGFloat = 250, headRadius: CGFloat = 70

pill(base, cream)
pill(short, cream)
// The playhead runs over the long caption and ends flush with its bottom edge.
pill(CGRect(x: playheadX - playheadWidth / 2, y: headCenterY, width: playheadWidth,
            height: base.maxY - headCenterY), yellow)
ctx.setFillColor(yellow)
ctx.addEllipse(in: CGRect(x: playheadX - headRadius, y: headCenterY - headRadius,
                          width: headRadius * 2, height: headRadius * 2))
ctx.fillPath()

let image = ctx.makeImage()!
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(dest, image, nil)
precondition(CGImageDestinationFinalize(dest))
print("wrote \(out)")
