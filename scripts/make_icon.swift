import Cocoa
import CoreGraphics

let size: CGFloat = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: nil,
    width: Int(size),
    height: Int(size),
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fatalError("Failed to create CGContext")
}

ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)

let inset: CGFloat = 92
let boxRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let squircle = CGPath(roundedRect: boxRect, cornerWidth: 192, cornerHeight: 192, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 34, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.35))
ctx.addPath(squircle)
ctx.setFillColor(CGColor(red: 0.12, green: 0.12, blue: 0.18, alpha: 1.0))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(squircle)
ctx.clip()
let bgColors = [
    CGColor(red: 0.192, green: 0.196, blue: 0.267, alpha: 1.0), // #313244
    CGColor(red: 0.098, green: 0.098, blue: 0.145, alpha: 1.0), // #191925
] as CFArray
let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0])!
ctx.drawLinearGradient(
    bgGrad,
    start: CGPoint(x: size / 2, y: boxRect.maxY),
    end: CGPoint(x: size / 2, y: boxRect.minY),
    options: []
)
ctx.restoreGState()

// Gauge track
let center = CGPoint(x: size / 2, y: size / 2 - 42)
let radius: CGFloat = 236
let startAngle: CGFloat = .pi * 1.18
let endAngle: CGFloat = -.pi * 0.18

ctx.setLineCap(.round)
ctx.setLineWidth(54)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.12))
ctx.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: true)
ctx.strokePath()

// Active gauge arc (mint -> warm amber -> coral)
let segments: [(CGFloat, CGFloat, CGColor)] = [
    (.pi * 1.18, .pi * 0.72, CGColor(red: 0.20, green: 0.82, blue: 0.52, alpha: 1.0)),
    (.pi * 0.72, .pi * 0.42, CGColor(red: 0.96, green: 0.65, blue: 0.26, alpha: 1.0)),
    (.pi * 0.42, .pi * 0.20, CGColor(red: 0.92, green: 0.42, blue: 0.34, alpha: 1.0)),
]
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 24, color: CGColor(red: 0.20, green: 0.82, blue: 0.52, alpha: 0.35))
for (s, e, c) in segments {
    ctx.setStrokeColor(c)
    ctx.addArc(center: center, radius: radius, startAngle: s, endAngle: e, clockwise: true)
    ctx.strokePath()
}
ctx.restoreGState()

// Needle
let needleAngle: CGFloat = .pi * 0.24
let tip = CGPoint(x: center.x + cos(needleAngle) * 185, y: center.y + sin(needleAngle) * 185)
ctx.setStrokeColor(CGColor(red: 1, green: 0.98, blue: 0.96, alpha: 1.0))
ctx.setLineWidth(30)
ctx.move(to: center)
ctx.addLine(to: tip)
ctx.strokePath()

// Center hub
ctx.setFillColor(CGColor(red: 1, green: 0.98, blue: 0.96, alpha: 1.0))
ctx.fillEllipse(in: CGRect(x: center.x - 36, y: center.y - 36, width: 72, height: 72))
ctx.setFillColor(CGColor(red: 0.12, green: 0.12, blue: 0.18, alpha: 1.0))
ctx.fillEllipse(in: CGRect(x: center.x - 16, y: center.y - 16, width: 32, height: 32))

guard let image = ctx.makeImage() else { fatalError("Failed to create image") }
let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/QuotaBar_1024.png"
let rep = NSBitmapImageRep(cgImage: image)
guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("Failed to encode PNG") }
try png.write(to: URL(fileURLWithPath: outPath))
print("ICON_OK: \(outPath)")
