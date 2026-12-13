import AppKit

/// Extracts the 19-color EQ line palette from a decoded `eqmain.bmp`.
/// Per the Winamp skin spec (Webamp `EQ_GRAPH_LINE_COLORS`) the palette is the
/// **vertical** 1×19 strip at x=115, y=294…312 of the decoded, top-down image.
/// Webamp maps the boosted (+12 dB) end of the curve to the strip's TOP pixel
/// (y=294) and the cut (−12 dB) end to the BOTTOM (y=312). We return the palette
/// **bottom→top** so index 0 = curve bottom (−12 dB) … index 18 = top (+12 dB),
/// matching `EQGraphColors` and `DefaultSkin.defaultEQLineColors()`.
enum EQLineColorReader {
    static let lineX = 115
    static let startY = 294
    static let count = 19

    /// The `EQ_PREAMP_LINE` sprite is a solid horizontal line at (0, 314) in the
    /// decoded eqmain image; its color is the preamp reference line drawn across
    /// the EQ graph.
    static let preampLineX = 0
    static let preampLineY = 314

    /// Reads the single `EQ_PREAMP_LINE` color, or nil if out of bounds.
    static func preampLineColor(rgba8 buffer: [UInt8], width: Int, height: Int) -> NSColor? {
        guard preampLineX >= 0, preampLineX < width,
              preampLineY >= 0, preampLineY < height,
              buffer.count >= width * height * 4 else { return nil }
        let o = (preampLineY * width + preampLineX) * 4
        return NSColor(srgbRed: CGFloat(buffer[o]) / 255,
                       green: CGFloat(buffer[o + 1]) / 255,
                       blue: CGFloat(buffer[o + 2]) / 255, alpha: 1)
    }

    /// `rgba8` is a top-down, row-major, 4-bytes-per-pixel (R,G,B,A) buffer.
    /// Returns 19 colors, or nil if the buffer can't contain the target pixels.
    static func colors(rgba8 buffer: [UInt8], width: Int, height: Int) -> [NSColor]? {
        guard lineX >= 0, lineX < width,
              startY >= 0, startY + count <= height,
              buffer.count >= width * height * 4 else { return nil }
        var out: [NSColor] = []
        out.reserveCapacity(count)
        for i in 0..<count {
            // i=0 -> y=312 (bottom, −12 dB) … i=18 -> y=294 (top, +12 dB).
            let y = startY + (count - 1 - i)
            let o = (y * width + lineX) * 4
            let r = CGFloat(buffer[o]) / 255
            let g = CGFloat(buffer[o + 1]) / 255
            let b = CGFloat(buffer[o + 2]) / 255
            out.append(NSColor(srgbRed: r, green: g, blue: b, alpha: 1))
        }
        return out
    }
}
