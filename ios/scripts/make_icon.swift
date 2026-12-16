// Draws the 1024 px app icon: the web app's apple-icon (a dark caption card
// with 上好 and two rows of caption lines) at App Store size.
// Usage: swift ios/scripts/make_icon.swift <output.png>
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.png"

// No alpha channel: App Store icons must be opaque.
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
// Flip so y grows downward, matching the 180 px original's layout.
ctx.translateBy(x: 0, y: size)
ctx.scaleBy(x: 1, y: -1)

let paper = NSColor(red: 0xFB / 255, green: 0xFB / 255, blue: 0xFA / 255, alpha: 1)
let ink = NSColor(red: 0x2F / 255, green: 0x34 / 255, blue: 0x37 / 255, alpha: 1)
paper.setFill()
ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

// The card, from the original's ~20...160 x 38...142 on 180 px.
let s = size / 180
let card = CGRect(x: 20 * s, y: 40 * s, width: 140 * s, height: 100 * s)
let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: [NSColor(white: 0.24, alpha: 1).cgColor, ink.cgColor, NSColor(white: 0.10, alpha: 1).cgColor] as CFArray,
                          locations: [0, 0.5, 1])!
ctx.saveGState()
ctx.addPath(CGPath(roundedRect: card, cornerWidth: 12 * s, cornerHeight: 12 * s, transform: nil))
ctx.clip()
ctx.drawLinearGradient(gradient, start: CGPoint(x: card.minX, y: card.minY), end: CGPoint(x: card.maxX, y: card.maxY), options: [])
ctx.restoreGState()

// 上好
let font = NSFont(name: "PingFangTC-Semibold", size: 30 * s) ?? NSFont.boldSystemFont(ofSize: 30 * s)
let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white, .kern: 12 * s]
let title = NSAttributedString(string: "上好", attributes: attrs)
ctx.saveGState()
ctx.translateBy(x: 0, y: size)
ctx.scaleBy(x: 1, y: -1)
NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
let titleSize = title.size()
title.draw(at: CGPoint(x: card.minX + 22 * s, y: size - (card.minY + 18 * s) - titleSize.height))
ctx.restoreGState()

// Two rows of caption lines.
NSColor.white.setFill()
func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat) {
    let r = CGRect(x: x * s, y: y * s, width: w * s, height: 4.5 * s)
    ctx.addPath(CGPath(roundedRect: r, cornerWidth: 2.25 * s, cornerHeight: 2.25 * s, transform: nil))
    ctx.fillPath()
}
bar(42, 104, 74); bar(122, 104, 18)
bar(42, 118, 36); bar(84, 118, 56)

NSGraphicsContext.restoreGraphicsState()
let image = ctx.makeImage()!
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(dest, image, nil)
precondition(CGImageDestinationFinalize(dest))
print("wrote \(out)")
