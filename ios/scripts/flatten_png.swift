// Rewrites PNGs without an alpha channel (App Store Connect refuses images that have one).
// Usage: swift scripts/flatten_png.swift file.png ...
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func pixels(_ image: CGImage, _ space: CGColorSpace) -> (CGContext, [UInt8]) {
    let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let count = image.width * image.height * 4
    return (context, Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self), count: count)))
}

func load(_ url: URL) -> CGImage {
    CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(url as CFURL, nil)!, 0, nil)!
}

for path in CommandLine.arguments.dropFirst() {
    let url = URL(fileURLWithPath: path)
    let image = load(url)
    let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
    let (context, before) = pixels(image, space)
    let out = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(out, context.makeImage()!, nil)
    guard CGImageDestinationFinalize(out) else { fatalError("could not write \(path)") }
    let (_, after) = pixels(load(url), space)
    let same = zip(before, after).enumerated().allSatisfy { $0.offset % 4 == 3 || $0.element.0 == $0.element.1 }
    print("\(path): \(image.width)x\(image.height) \(same ? "pixels unchanged" : "PIXELS CHANGED")")
}
