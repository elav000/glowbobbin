import CoreGraphics

/// A decoded 32×32 (or w×h) cursor image with its hotspot; `rgba` is top-down,
/// row-major, 4 bytes/pixel.
struct CURImage {
    let width: Int
    let height: Int
    let hotspot: CGPoint
    let rgba: [UInt8]
}

/// Decodes one embedded CUR/ICO `icon` payload (ICONDIR + entry + 8bpp DIB with
/// a 1bpp AND mask). Pure; returns nil on any malformed/unsupported input.
enum CURDecoder {
    static func decode(_ d: [UInt8]) -> CURImage? {
        guard d.count >= 6 + 16 else { return nil }
        func u16(_ o: Int) -> Int { Int(d[o]) | (Int(d[o + 1]) << 8) }
        func u32(_ o: Int) -> Int {
            Int(d[o]) | (Int(d[o + 1]) << 8) | (Int(d[o + 2]) << 16) | (Int(d[o + 3]) << 24)
        }
        guard u16(2) == 2, u16(4) >= 1 else { return nil }   // ICONDIR type=2 (cursor), count>=1
        let e = 6                                       // first ICONDIRENTRY
        let hotX = u16(e + 4), hotY = u16(e + 6)
        let bytesInRes = u32(e + 8), imgOff = u32(e + 12)
        guard bytesInRes >= 40, imgOff >= 0,
              imgOff + 40 <= d.count, imgOff + bytesInRes <= d.count else { return nil }
        let resEnd = imgOff + bytesInRes                // never read past the declared resource
        let biSize = u32(imgOff)
        guard biSize >= 40 else { return nil }
        let biW = Int(Int32(truncatingIfNeeded: UInt32(u32(imgOff + 4))))
        let biH = Int(Int32(truncatingIfNeeded: UInt32(u32(imgOff + 8))))
        let biPlanes = u16(imgOff + 12), biBitCount = u16(imgOff + 14)
        let biComp = u32(imgOff + 16)
        var biClrUsed = u32(imgOff + 32)
        guard biBitCount == 8, biComp == 0, biPlanes == 1,
              biW > 0, biH > 0, biH % 2 == 0 else { return nil }
        let W = biW, H = biH / 2
        guard hotX >= 0, hotX < W, hotY >= 0, hotY < H else { return nil }
        guard biClrUsed >= 0, biClrUsed <= 256 else { return nil }
        if biClrUsed == 0 { biClrUsed = 256 }
        let palOff = imgOff + biSize
        guard palOff + biClrUsed * 4 <= resEnd else { return nil }
        var palette = [(UInt8, UInt8, UInt8)](repeating: (0, 0, 0), count: biClrUsed)
        for i in 0..<biClrUsed {
            let p = palOff + i * 4
            palette[i] = (d[p + 2], d[p + 1], d[p])     // R,G,B from B,G,R,x
        }
        let xorStride = ((W * 8 + 31) / 32) * 4
        let andStride = ((W + 31) / 32) * 4
        let xorOff = palOff + biClrUsed * 4
        let andOff = xorOff + xorStride * H
        guard andOff + andStride * H <= resEnd else { return nil }
        var out = [UInt8](repeating: 0, count: W * H * 4)
        for row in 0..<H {
            let src = H - 1 - row                       // bottom-up -> top-down
            for x in 0..<W {
                let idx = Int(d[xorOff + src * xorStride + x])
                guard idx < palette.count else { return nil }
                let andByte = d[andOff + src * andStride + (x >> 3)]
                let transparent = (andByte >> (7 - (x & 7))) & 1 == 1   // MSB-first
                let o = (row * W + x) * 4
                if transparent {
                    out[o] = 0; out[o + 1] = 0; out[o + 2] = 0; out[o + 3] = 0
                } else {
                    let (r, g, b) = palette[idx]
                    out[o] = r; out[o + 1] = g; out[o + 2] = b; out[o + 3] = 255
                }
            }
        }
        return CURImage(width: W, height: H,
                        hotspot: CGPoint(x: hotX, y: hotY), rgba: out)
    }
}
