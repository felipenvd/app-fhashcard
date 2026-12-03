import AppKit
import Foundation

let size: CGFloat = 1024
let output = URL(fileURLWithPath: CommandLine.arguments[1])
let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
    bytesPerRow: 0, bitsPerPixel: 0
)!
let context = NSGraphicsContext(bitmapImageRep: bitmap)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context
context.imageInterpolation = .high
context.cgContext.clear(CGRect(x: 0, y: 0, width: size, height: size))

func color(_ hex: UInt32) -> NSColor {
    NSColor(
        red: CGFloat((hex >> 16) & 255) / 255,
        green: CGFloat((hex >> 8) & 255) / 255,
        blue: CGFloat(hex & 255) / 255, alpha: 1
    )
}

func rounded(_ rect: CGRect, radius: CGFloat, fill: UInt32, stroke: UInt32? = nil, width: CGFloat = 0) {
    let shape = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    color(fill).setFill()
    shape.fill()
    if let stroke {
        color(stroke).setStroke()
        shape.lineWidth = width
        shape.stroke()
    }
}

rounded(CGRect(x: 98, y: 88, width: 828, height: 828), radius: 180, fill: 0x213C2B)
rounded(CGRect(x: 98, y: 104, width: 828, height: 828), radius: 180, fill: 0x365B41, stroke: 0x4D7054, width: 4)

func card(at x: CGFloat, _ y: CGFloat, rotation: CGFloat, front: Bool) {
    NSGraphicsContext.saveGraphicsState()
    let transform = AffineTransform(translationByX: x, byY: y)
    (transform as NSAffineTransform).concat()
    (AffineTransform(rotationByDegrees: rotation) as NSAffineTransform).concat()
    let body = CGRect(x: -229, y: -155, width: 458, height: 310)
    rounded(body.offsetBy(dx: 0, dy: -11), radius: 44, fill: 0x202E24)
    rounded(body, radius: 44, fill: front ? 0xFCFCF6 : 0xABC0A6,
            stroke: front ? 0xCDD6C9 : 0xC5D5C0, width: 3)
    if front {
        color(0x365B41).setFill()
        NSBezierPath(ovalIn: CGRect(x: -163, y: 49, width: 34, height: 34)).fill()
        rounded(CGRect(x: -165, y: -15, width: 262, height: 15), radius: 7.5, fill: 0x65806C)
        rounded(CGRect(x: -165, y: -64, width: 184, height: 14), radius: 7, fill: 0xBBCABC)
    }
    NSGraphicsContext.restoreGraphicsState()
}

card(at: 572, 493, rotation: -17, front: false)
card(at: 469, 546, rotation: 12, front: true)
NSGraphicsContext.restoreGraphicsState()

let data = bitmap.representation(using: .png, properties: [:])!
try data.write(to: output)
