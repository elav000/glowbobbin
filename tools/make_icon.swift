import AppKit
import CoreGraphics

// Generates GlowBobbin's app-icon artwork (original, no copyrighted marks): a
// squircle filled with a classic spectrum-analyzer — vertical bars that run
// blue -> cyan -> green -> yellow -> red bottom to top, each with a peak cap,
// on a near-black backdrop. Renders a 1024x1024 master PNG headless.

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "./icon_1024.png"
let S: CGFloat = 1024
let space = CGColorSpaceCreateDeviceRGB()

let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8,
                    bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.translateBy(x: 0, y: S)
ctx.scaleBy(x: 1, y: -1)

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [r, g, b, a])!
}
func roundedPath(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}
func gradient(_ colors: [CGColor], _ locations: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations)!
}

// Squircle body with a soft drop shadow.
let margin: CGFloat = 96
let body = CGRect(x: margin, y: margin - 10, width: S - margin * 2, height: S - margin * 2)
let radius: CGFloat = 232

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 26), blur: 46, color: rgb(0, 0.03, 0.08, 0.55))
ctx.addPath(roundedPath(body, radius))
ctx.setFillColor(rgb(0.02, 0.03, 0.05))
ctx.fillPath()
ctx.restoreGState()

// Everything else is clipped to the squircle.
ctx.saveGState()
ctx.addPath(roundedPath(body, radius))
ctx.clip()

// Near-black backdrop with a faint blue lift.
let bg = gradient([rgb(0.06, 0.09, 0.14), rgb(0.02, 0.03, 0.05)], [0, 1])
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: body.minY),
                       end: CGPoint(x: 0, y: body.maxY), options: [])

// Spectrum bars fill the icon.
let inner = body.insetBy(dx: 96, dy: 116)
let heights: [CGFloat] = [0.58, 0.80, 0.97, 0.70, 0.90, 0.52, 0.82, 0.66, 0.94]
let count = heights.count
let gap: CGFloat = inner.width * 0.028
let barW = (inner.width - gap * CGFloat(count - 1)) / CGFloat(count)

// Amplitude palette (bottom -> top of the full track).
let spectrum = gradient(
    [rgb(0.12, 0.35, 1.00),   // blue
     rgb(0.00, 0.85, 1.00),   // cyan
     rgb(0.00, 0.90, 0.35),   // green
     rgb(1.00, 0.92, 0.20),   // yellow
     rgb(1.00, 0.55, 0.10),   // orange
     rgb(1.00, 0.20, 0.15)],  // red
    [0, 0.22, 0.45, 0.66, 0.83, 1.0])

for (i, h) in heights.enumerated() {
    let x = inner.minX + CGFloat(i) * (barW + gap)
    let barHeight = inner.height * h
    let barRect = CGRect(x: x, y: inner.maxY - barHeight, width: barW, height: barHeight)

    // Clip to the filled portion, then draw the full-height gradient so short
    // bars stay blue/green and tall bars reach red (classic analyzer mapping).
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: barRect, cornerWidth: barW * 0.18, cornerHeight: barW * 0.18, transform: nil))
    ctx.clip()
    ctx.drawLinearGradient(spectrum, start: CGPoint(x: 0, y: inner.maxY),
                           end: CGPoint(x: 0, y: inner.minY), options: [])
    ctx.restoreGState()

    // Peak cap floating just above the bar.
    let capGap = inner.height * 0.03
    let capH = barW * 0.16
    let capY = barRect.minY - capGap - capH
    ctx.setFillColor(rgb(1, 1, 1, 0.92))
    ctx.fill(CGRect(x: x, y: capY, width: barW, height: capH))
}

// Soft gel highlight across the top for a hint of macOS gloss.
let glossRect = CGRect(x: body.minX, y: body.minY, width: body.width, height: body.height * 0.42)
ctx.saveGState()
ctx.addPath(CGPath(roundedRect: glossRect.insetBy(dx: 26, dy: 18),
                   cornerWidth: 180, cornerHeight: 180, transform: nil))
ctx.clip()
let gloss = gradient([rgb(1, 1, 1, 0.16), rgb(1, 1, 1, 0.0)], [0, 1])
ctx.drawLinearGradient(gloss, start: CGPoint(x: 0, y: glossRect.minY),
                       end: CGPoint(x: 0, y: glossRect.maxY), options: [])
ctx.restoreGState()

ctx.restoreGState()   // end body clip

// Subtle outer rim.
ctx.addPath(roundedPath(body, radius))
ctx.setStrokeColor(rgb(1, 1, 1, 0.16))
ctx.setLineWidth(4)
ctx.strokePath()

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: outPath))
print("Wrote icon master to \(outPath)")
