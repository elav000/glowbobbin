import AppKit
import CoreGraphics

// Generates the GlowBobbin .dmg window background: a soft aqua panel with the app
// name and an arrow pointing from the app icon toward the Applications folder.
// Rendered headless (600x400, matching the installer window's content size).

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "./dmg_background.png"
let W = 600, H = 400
let space = CGColorSpaceCreateDeviceRGB()

let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8,
                    bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.translateBy(x: 0, y: CGFloat(H))
ctx.scaleBy(x: 1, y: -1)

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [r, g, b, a])!
}

// Background gradient.
let grad = CGGradient(colorsSpace: space,
                      colors: [rgb(0.93, 0.98, 1.0), rgb(0.80, 0.91, 0.98)] as CFArray,
                      locations: [0, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0),
                       end: CGPoint(x: 0, y: CGFloat(H)), options: [])

// NSString drawing uses the current graphics context.
let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = nsCtx

func draw(_ text: String, _ font: NSFont, _ color: NSColor, centerX: CGFloat, y: CGFloat) {
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
    let s = text as NSString
    let size = s.size(withAttributes: attrs)
    s.draw(at: NSPoint(x: centerX - size.width / 2, y: y), withAttributes: attrs)
}

draw("GlowBobbin", NSFont.systemFont(ofSize: 34, weight: .bold),
     NSColor(srgbRed: 0.05, green: 0.30, blue: 0.55, alpha: 1), centerX: 300, y: 40)
draw("Drag GlowBobbin onto the Applications folder to install",
     NSFont.systemFont(ofSize: 14, weight: .medium),
     NSColor(srgbRed: 0.20, green: 0.35, blue: 0.50, alpha: 1), centerX: 300, y: 86)

NSGraphicsContext.restoreGraphicsState()

// Arrow from ~x=245 to ~x=355 at the icon row (y≈220).
let y: CGFloat = 220
ctx.setFillColor(rgb(0.10, 0.55, 0.85, 0.9))
ctx.setStrokeColor(rgb(0.10, 0.55, 0.85, 0.9))
ctx.setLineWidth(10)
ctx.setLineCap(.round)
ctx.beginPath()
ctx.move(to: CGPoint(x: 240, y: y))
ctx.addLine(to: CGPoint(x: 345, y: y))
ctx.strokePath()
// Arrow head.
ctx.beginPath()
ctx.move(to: CGPoint(x: 340, y: y - 22))
ctx.addLine(to: CGPoint(x: 372, y: y))
ctx.addLine(to: CGPoint(x: 340, y: y + 22))
ctx.closePath()
ctx.fillPath()

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: outPath))
print("Wrote dmg background to \(outPath)")
