import AppKit

/// Ready-to-set cursors built from decoded steps, plus a cumulative timeline so
/// a controller can pick the current frame from elapsed wall-clock time.
final class AnimatedCursor {
    private let cursors: [NSCursor]
    private let ends: [TimeInterval]      // cumulative end time per step
    let totalDuration: TimeInterval

    var isAnimated: Bool { cursors.count > 1 }

    init?(steps: [CursorStep]) {
        guard !steps.isEmpty else { return nil }
        var cs: [NSCursor] = []
        var es: [TimeInterval] = []
        var acc: TimeInterval = 0
        for s in steps {
            cs.append(AnimatedCursor.makeCursor(s.image))
            acc += max(s.duration, 1.0 / 60.0)
            es.append(acc)
        }
        cursors = cs; ends = es; totalDuration = acc
    }

    func cursor(atElapsed t: TimeInterval) -> NSCursor {
        guard cursors.count > 1, totalDuration > 0 else { return cursors[0] }
        let phase = t.truncatingRemainder(dividingBy: totalDuration)
        let p = phase < 0 ? phase + totalDuration : phase
        for (i, end) in ends.enumerated() where p < end { return cursors[i] }
        return cursors[cursors.count - 1]
    }

    /// Seconds from `elapsed` until the current step ends (for scheduling the
    /// next frame precisely). Returns `totalDuration` for a static cursor.
    func secondsUntilNextStep(elapsed t: TimeInterval) -> TimeInterval {
        guard cursors.count > 1, totalDuration > 0 else { return totalDuration }
        let phase = t.truncatingRemainder(dividingBy: totalDuration)
        let p = phase < 0 ? phase + totalDuration : phase
        for end in ends where p < end { return max(1.0 / 120.0, end - p) }
        return max(1.0 / 120.0, totalDuration - p)
    }

    private static func makeCursor(_ img: CURImage) -> NSCursor {
        let W = img.width, H = img.height
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W, pixelsHigh: H,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                   isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: W * 4, bitsPerPixel: 32)!
        _ = img.rgba.withUnsafeBytes { src in
            memcpy(rep.bitmapData!, src.baseAddress!, W * H * 4)
        }
        let image = NSImage(size: NSSize(width: W, height: H))
        image.addRepresentation(rep)
        // Windows hotspot is top-left, same as NSCursor — pass directly.
        return NSCursor(image: image, hotSpot: img.hotspot)
    }
}
