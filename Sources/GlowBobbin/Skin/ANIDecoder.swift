import Foundation

/// One animation step: an image shown for `duration` seconds.
struct CursorStep {
    let image: CURImage
    let duration: TimeInterval
}

/// Parses a Windows Animated Cursor (RIFF/ACON) into ordered steps. Also accepts
/// a bare CUR (no RIFF) as a single static step. Pure; nil on malformed input.
enum ANIDecoder {
    static func decode(_ d: [UInt8]) -> [CursorStep]? {
        // Bare CUR fallback.
        if !(d.count >= 12 && Array(d[0..<4]) == Array("RIFF".utf8)
             && Array(d[8..<12]) == Array("ACON".utf8)) {
            if let img = CURDecoder.decode(d) { return [CursorStep(image: img, duration: 1.0 / 60.0)] }
            return nil
        }
        func u32(_ o: Int) -> Int {
            Int(d[o]) | (Int(d[o + 1]) << 8) | (Int(d[o + 2]) << 16) | (Int(d[o + 3]) << 24)
        }
        let riffEnd = min(d.count, 8 + u32(4))    // never trust the declared size past the buffer
        guard riffEnd >= 12 else { return nil }
        var cSteps = 0, iDispRate = 6
        var rate: [Int]? = nil, seq: [Int]? = nil
        var frames: [CURImage?] = []

        func walk(_ start: Int, _ end: Int, _ depth: Int) {
            guard depth <= 8 else { return }
            var o = start
            while o + 8 <= end {
                let id = String(decoding: d[o..<o + 4], as: UTF8.self)
                let size = u32(o + 4)
                let body = o + 8
                guard body + size <= end else { break }
                switch id {
                case "anih":
                    if size >= 36 {
                        cSteps = u32(body + 8)
                        iDispRate = max(1, u32(body + 28))   // iDispRate is at +28 (+32 is bfAttributes)
                    }
                case "rate":
                    rate = stride(from: body, to: body + size - 3, by: 4).map { u32($0) }
                case "seq ":
                    seq = stride(from: body, to: body + size - 3, by: 4).map { u32($0) }
                case "LIST":
                    if size >= 4, String(decoding: d[body..<body + 4], as: UTF8.self) == "fram" {
                        walk(body + 4, body + size, depth + 1)
                    }
                case "icon":
                    frames.append(CURDecoder.decode(Array(d[body..<body + size])))
                default:
                    break
                }
                o = body + size + (size & 1)            // word-align
            }
        }
        walk(12, riffEnd, 0)

        guard !frames.isEmpty else { return nil }
        // Clamp: a step can only reference a frame (index < frames.count) or a
        // seq entry, so steps beyond that produce nothing. Bound the loop to
        // avoid a multi-billion-iteration freeze on a crafted/corrupt cSteps.
        let cap = max(frames.count, seq?.count ?? 0)
        let stepCount = min(cSteps > 0 ? cSteps : (seq?.count ?? frames.count), cap)
        var steps: [CursorStep] = []
        for i in 0..<stepCount {
            // Missing seq entries fall back to frame index i (many cursors have no seq).
            let frameIndex = (seq != nil && i < seq!.count) ? seq![i] : i
            guard frameIndex >= 0, frameIndex < frames.count, let img = frames[frameIndex] else { continue }
            let jiffies = (rate != nil && i < rate!.count) ? rate![i] : iDispRate
            steps.append(CursorStep(image: img, duration: TimeInterval(max(1, jiffies)) / 60.0))
        }
        return steps.isEmpty ? nil : steps
    }
}
