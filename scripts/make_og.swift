import Cocoa
import CoreGraphics

let width: CGFloat = 1200
let height: CGFloat = 630

let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(width),
    pixelsHigh: Int(height),
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!

NSGraphicsContext.saveGraphicsState()
let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = nsCtx
let ctx = nsCtx.cgContext
ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)

// Solid editorial dark background #0D0E12
ctx.setFillColor(CGColor(red: 0.051, green: 0.055, blue: 0.071, alpha: 1.0))
ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

// Subtle architectural hairline grid
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.035))
ctx.setLineWidth(1)
let step: CGFloat = 60
var x: CGFloat = 0
while x <= width {
    ctx.move(to: CGPoint(x: x, y: 0))
    ctx.addLine(to: CGPoint(x: x, y: height))
    x += step
}
var y: CGFloat = 0
while y <= height {
    ctx.move(to: CGPoint(x: 0, y: y))
    ctx.addLine(to: CGPoint(x: width, y: y))
    y += step
}
ctx.strokePath()

// Outer crisp border frame
let frameRect = CGRect(x: 40, y: 40, width: width - 80, height: height - 80)
let framePath = CGPath(roundedRect: frameRect, cornerWidth: 20, cornerHeight: 20, transform: nil)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.09))
ctx.setLineWidth(1.5)
ctx.addPath(framePath)
ctx.strokePath()

// Gauge icon badge on left
let badgeRect = CGRect(x: 96, y: 382, width: 88, height: 88)
let badgePath = CGPath(roundedRect: badgeRect, cornerWidth: 22, cornerHeight: 22, transform: nil)
ctx.setFillColor(CGColor(red: 0.11, green: 0.115, blue: 0.15, alpha: 1.0))
ctx.addPath(badgePath)
ctx.fillPath()
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.12))
ctx.setLineWidth(1.5)
ctx.addPath(badgePath)
ctx.strokePath()

let gCenter = CGPoint(x: badgeRect.midX, y: badgeRect.midY - 4)
ctx.setLineCap(.round)
ctx.setLineWidth(7)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
ctx.addArc(center: gCenter, radius: 24, startAngle: .pi * 1.18, endAngle: -.pi * 0.18, clockwise: true)
ctx.strokePath()
ctx.setStrokeColor(CGColor(red: 0.29, green: 0.87, blue: 0.50, alpha: 1.0))
ctx.addArc(center: gCenter, radius: 24, startAngle: .pi * 1.18, endAngle: .pi * 0.24, clockwise: true)
ctx.strokePath()
ctx.setStrokeColor(CGColor(red: 0.96, green: 0.97, blue: 0.99, alpha: 1.0))
ctx.setLineWidth(4.5)
ctx.move(to: gCenter)
ctx.addLine(to: CGPoint(x: gCenter.x + cos(.pi * 0.24) * 18, y: gCenter.y + sin(.pi * 0.24) * 18))
ctx.strokePath()

// Title
let titleAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 78, weight: .bold),
    .foregroundColor: NSColor(srgbRed: 0.96, green: 0.97, blue: 0.99, alpha: 1.0),
    .kern: -2.2,
]
NSAttributedString(string: "QuotaBar", attributes: titleAttrs)
    .draw(at: CGPoint(x: 96, y: 266))

// Subtitle
let subAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 30, weight: .regular),
    .foregroundColor: NSColor(srgbRed: 0.62, green: 0.65, blue: 0.72, alpha: 1.0),
]
NSAttributedString(string: "AI quotas & API spend in your macOS menu bar.", attributes: subAttrs)
    .draw(at: CGPoint(x: 96, y: 212))

// Monospace install pill
let pillRect = CGRect(x: 96, y: 102, width: 520, height: 58)
let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 12, cornerHeight: 12, transform: nil)
ctx.setFillColor(CGColor(red: 0.09, green: 0.095, blue: 0.125, alpha: 1.0))
ctx.addPath(pillPath)
ctx.fillPath()
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.14))
ctx.setLineWidth(1.2)
ctx.addPath(pillPath)
ctx.strokePath()

let cmdAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.monospacedSystemFont(ofSize: 20, weight: .medium),
    .foregroundColor: NSColor(srgbRed: 0.88, green: 0.90, blue: 0.94, alpha: 1.0),
]
NSAttributedString(string: "brew install --cask Andl4l/tap/quotabar", attributes: cmdAttrs)
    .draw(at: CGPoint(x: 122, y: 119))

// Right-side metadata spec stack
let specTitleAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.monospacedSystemFont(ofSize: 16, weight: .medium),
    .foregroundColor: NSColor(srgbRed: 0.50, green: 0.53, blue: 0.60, alpha: 1.0),
]
let specs = [
    "813 KB · PURE SWIFT",
    "MACOS 13+ · ARM64",
    "KEYCHAIN ENCRYPTED",
    "OPEN SOURCE · MIT",
]
for (i, line) in specs.enumerated() {
    let attr = NSAttributedString(string: line, attributes: specTitleAttrs)
    let sz = attr.size()
    attr.draw(at: CGPoint(x: width - 96 - sz.width, y: 118 + CGFloat(specs.count - 1 - i) * 32))
}

// Mini floating widget card on top right
let cardRect = CGRect(x: 800, y: 296, width: 304, height: 196)
let cardPath = CGPath(roundedRect: cardRect, cornerWidth: 16, cornerHeight: 16, transform: nil)
ctx.setFillColor(CGColor(red: 0.10, green: 0.106, blue: 0.14, alpha: 1.0))
ctx.addPath(cardPath)
ctx.fillPath()
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.13))
ctx.setLineWidth(1.2)
ctx.addPath(cardPath)
ctx.strokePath()

let rowLabelAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 14, weight: .medium),
    .foregroundColor: NSColor(srgbRed: 0.85, green: 0.87, blue: 0.92, alpha: 1.0),
]
let rowPctAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .semibold),
    .foregroundColor: NSColor(srgbRed: 0.96, green: 0.97, blue: 0.99, alpha: 1.0),
]
let barData: [(String, String, CGFloat, CGColor)] = [
    ("Gemini · 5-Hour", "71%", 0.71, CGColor(red: 0.29, green: 0.87, blue: 0.50, alpha: 1.0)),
    ("OpenRouter", "79%", 0.79, CGColor(red: 0.29, green: 0.87, blue: 0.50, alpha: 1.0)),
    ("Anthropic MTD", "84%", 0.84, CGColor(red: 0.29, green: 0.87, blue: 0.50, alpha: 1.0)),
]
for (idx, item) in barData.enumerated() {
    let baseY = cardRect.maxY - 46 - CGFloat(idx) * 56
    NSAttributedString(string: item.0, attributes: rowLabelAttrs).draw(at: CGPoint(x: cardRect.minX + 22, y: baseY))
    let pStr = NSAttributedString(string: item.1, attributes: rowPctAttrs)
    pStr.draw(at: CGPoint(x: cardRect.maxX - 22 - pStr.size().width, y: baseY))

    let track = CGRect(x: cardRect.minX + 22, y: baseY - 14, width: cardRect.width - 44, height: 6)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.10))
    ctx.addPath(CGPath(roundedRect: track, cornerWidth: 3, cornerHeight: 3, transform: nil))
    ctx.fillPath()

    let fill = CGRect(x: track.minX, y: track.minY, width: track.width * item.2, height: track.height)
    ctx.setFillColor(item.3)
    ctx.addPath(CGPath(roundedRect: fill, cornerWidth: 3, cornerHeight: 3, transform: nil))
    ctx.fillPath()
}

NSGraphicsContext.restoreGraphicsState()

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "docs/og-card.png"
guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fatalError("Failed to encode PNG")
}
try pngData.write(to: URL(fileURLWithPath: outPath))
print("OG_CARD_OK: \(outPath)")
