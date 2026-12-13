import AppKit
import CoreGraphics

// Generates an original, synthetic classic-Winamp-layout skin (.wsz) for
// testing the WSZSkin renderer. All art is solid-color blocks — no copyrighted
// bitmaps. Uses headless CoreGraphics (no window server needed).

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "./_skinsrc"
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let space = CGColorSpaceCreateDeviceRGB()

func makeBMP(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> Data {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                        bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    // Flip to top-left origin so draw rects use Winamp (y-down) coordinates.
    ctx.translateBy(x: 0, y: CGFloat(h))
    ctx.scaleBy(x: 1, y: -1)
    draw(ctx)
    let cg = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: cg)
    return rep.representation(using: .bmp, properties: [:])!
}

func fill(_ ctx: CGContext, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: NSColor) {
    ctx.setFillColor(c.cgColor)
    ctx.fill(CGRect(x: x, y: y, width: w, height: h))
}

func write(_ name: String, _ data: Data) {
    try! data.write(to: URL(fileURLWithPath: outDir).appendingPathComponent(name))
}

let teal = NSColor(srgbRed: 0.0, green: 0.45, blue: 0.5, alpha: 1)
let dark = NSColor(srgbRed: 0.05, green: 0.1, blue: 0.12, alpha: 1)
let amber = NSColor(srgbRed: 1.0, green: 0.7, blue: 0.1, alpha: 1)

// main.bmp — teal panel, dark LCD, amber colon baked in.
write("main.bmp", makeBMP(275, 116) { c in
    fill(c, 0, 0, 275, 116, teal)
    fill(c, 20, 22, 244, 30, dark)
    fill(c, 71, 30, 2, 2, amber); fill(c, 71, 35, 2, 2, amber)
})

// titlebar.bmp — selected row y=0..14, inactive y=15..29; buttons top-left.
write("titlebar.bmp", makeBMP(350, 60) { c in
    fill(c, 27, 0, 275, 14, NSColor(srgbRed: 0.2, green: 0.55, blue: 0.6, alpha: 1))
    fill(c, 27, 15, 275, 14, NSColor(srgbRed: 0.15, green: 0.3, blue: 0.32, alpha: 1))
    fill(c, 9, 0, 9, 9, amber)
    fill(c, 18, 0, 9, 9, .red)
})

// cbuttons.bmp — 6 transport buttons, active row below.
write("cbuttons.bmp", makeBMP(140, 40) { c in
    let cols: [NSColor] = [.systemBlue, .systemGreen, .systemYellow, .systemRed, .systemPurple, .systemOrange]
    let xs: [CGFloat] = [0, 23, 46, 69, 92, 114]
    let ws: [CGFloat] = [23, 23, 23, 23, 23, 22]
    for i in 0..<6 {
        fill(c, xs[i], 0, ws[i], 18, cols[i])
        fill(c, xs[i], 18, ws[i], 18, cols[i].blended(withFraction: 0.4, of: .white)!)
    }
})

// posbar.bmp — bg + thumb + active thumb.
write("posbar.bmp", makeBMP(307, 10) { c in
    fill(c, 0, 0, 248, 10, dark)
    fill(c, 248, 0, 29, 10, amber)
    fill(c, 278, 0, 29, 10, .white)
})

// volume.bmp / balance.bmp — bg 420 tall + thumbs at y422.
write("volume.bmp", makeBMP(68, 433) { c in
    fill(c, 0, 0, 68, 420, dark)
    fill(c, 0, 422, 14, 11, .white)
    fill(c, 15, 422, 14, 11, amber)
})
write("balance.bmp", makeBMP(47, 433) { c in
    fill(c, 9, 0, 38, 420, dark)
    fill(c, 0, 422, 14, 11, .white)
    fill(c, 15, 422, 14, 11, amber)
})

// shufrep.bmp — repeat col x0..28, shuffle x28..75, 4 rows of 15.
write("shufrep.bmp", makeBMP(75, 90) { c in
    for r in 0..<4 {
        fill(c, 0, CGFloat(r*15), 28, 15, NSColor(white: 0.3 + Double(r)*0.15, alpha: 1))
        fill(c, 28, CGFloat(r*15), 47, 15, NSColor(srgbRed: 0.2, green: 0.4 + Double(r)*0.12, blue: 0.4, alpha: 1))
    }
})

// monoster.bmp — selected row y0, unselected y12.
write("monoster.bmp", makeBMP(56, 24) { c in
    fill(c, 0, 0, 29, 12, amber); fill(c, 29, 0, 27, 12, amber)
    fill(c, 0, 12, 29, 12, NSColor(white: 0.25, alpha: 1))
    fill(c, 29, 12, 27, 12, NSColor(white: 0.25, alpha: 1))
})

// playpaus.bmp — play/pause/stop indicators.
write("playpaus.bmp", makeBMP(45, 9) { c in
    fill(c, 0, 0, 9, 9, .green)
    fill(c, 9, 0, 9, 9, .yellow)
    fill(c, 18, 0, 9, 9, .red)
})

// numbers.bmp — 10 digit cells 9x13; amber bar grows with digit.
write("numbers.bmp", makeBMP(99, 13) { c in
    for n in 0..<10 {
        fill(c, CGFloat(n*9), 0, 9, 13, dark)
        fill(c, CGFloat(n*9)+2, 2, 5, CGFloat(2 + n), amber)
    }
})

// text.bmp — 31 cols x 3 rows of 5x6 cells; checker to prove glyph slicing.
write("text.bmp", makeBMP(155, 18) { c in
    for row in 0..<3 {
        for col in 0..<31 {
            fill(c, CGFloat(col*5), CGFloat(row*6), 5, 6, (row + col) % 2 == 0 ? amber : dark)
        }
    }
})

// pledit.bmp — title/left/right/bottom tiles + the bottom-bar popup menus.
write("pledit.bmp", makeBMP(300, 190) { c in
    fill(c, 0, 0, 300, 110, NSColor(srgbRed: 0.1, green: 0.2, blue: 0.22, alpha: 1))
    fill(c, 26, 0, 100, 20, NSColor(srgbRed: 0.2, green: 0.5, blue: 0.55, alpha: 1))
    fill(c, 26, 21, 100, 20, NSColor(srgbRed: 0.12, green: 0.3, blue: 0.33, alpha: 1))
    fill(c, 0, 42, 12, 29, teal)
    fill(c, 31, 42, 20, 29, teal)
    fill(c, 179, 0, 25, 38, teal)
    // Scrollbar handle (normal + selected), 8x18 each.
    fill(c, 52, 53, 8, 18, amber)
    fill(c, 61, 53, 8, 18, NSColor.white)

    // Menu region (y 111...185): per menu, a column of 22x18 item tiles with a
    // brighter "highlighted" copy 23px to its right, plus a 3px accent bar.
    let itemBG = NSColor(srgbRed: 0.08, green: 0.16, blue: 0.18, alpha: 1)
    let itemHL = NSColor(srgbRed: 0.15, green: 0.55, blue: 0.6, alpha: 1)
    for (x, rows) in [(0.0, 3), (54.0, 4), (104.0, 3), (154.0, 3), (204.0, 3)] {
        for row in 0..<rows {
            let y = 111.0 + CGFloat(row) * 19.0
            fill(c, x, y, 22, 18, itemBG)
            fill(c, x + 23, y, 22, 18, itemHL)
            // A dash per row so the tiles are visually distinguishable.
            fill(c, x + 3, y + 8, 6 + CGFloat(row) * 3, 2, amber)
            fill(c, x + 26, y + 8, 6 + CGFloat(row) * 3, 2, NSColor.white)
        }
    }
    for (x, h) in [(48.0, 54.0), (100.0, 72.0), (150.0, 54.0), (200.0, 54.0), (250.0, 54.0)] {
        fill(c, x, 111, 3, h, amber)
    }
})

// eqmain.bmp — background + title bars + slider thumb.
write("eqmain.bmp", makeBMP(275, 315) { c in
    fill(c, 0, 0, 275, 116, NSColor(srgbRed: 0.0, green: 0.35, blue: 0.4, alpha: 1))
    fill(c, 0, 134, 275, 14, NSColor(srgbRed: 0.2, green: 0.55, blue: 0.6, alpha: 1))
    fill(c, 0, 149, 275, 14, NSColor(srgbRed: 0.15, green: 0.3, blue: 0.32, alpha: 1))
    fill(c, 0, 164, 11, 11, amber)
})

// pledit.txt — distinctive colors to verify parsing.
write("pledit.txt", """
[Text]
Normal=#00E0B0
Current=#FFFFFF
NormalBG=#04222A
SelectedBG=#0A6070
""".data(using: .utf8)!)

print("Wrote skin source to \(outDir)")
