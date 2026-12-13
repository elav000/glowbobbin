import CoreGraphics

/// Which window/mode a `region.txt` section shapes.
enum RegionSection: String {
    case normal, windowShade, equalizer, equalizerWS
}

/// Pure parser for a classic Winamp `region.txt`. Coordinates are the base
/// 275×116 space, top-left origin. Never throws or traps; malformed input
/// yields fewer or no polygons.
enum RegionParser {
    static func parse(_ text: String) -> [RegionSection: [[CGPoint]]] {
        var result: [RegionSection: [[CGPoint]]] = [:]
        var section: RegionSection?
        var sizes: [Int] = []
        var points: [CGPoint] = []

        func flush() {
            defer { sizes = []; points = [] }   // always reset, even for unknown/nil sections
            guard let section else { return }
            let polys = slice(points: points, sizes: sizes)
            if !polys.isEmpty { result[section] = polys }
        }

        for raw in text.components(separatedBy: .newlines) {
            var line = raw
            if let semi = line.firstIndex(of: ";") { line = String(line[..<semi]) } // strip comment
            line = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            if line.hasPrefix("[") && line.hasSuffix("]") {
                flush()
                let name = line.dropFirst().dropLast()
                    .trimmingCharacters(in: .whitespaces).lowercased()
                switch name {
                case "normal": section = .normal
                case "windowshade": section = .windowShade
                case "equalizer": section = .equalizer
                case "equalizerws": section = .equalizerWS
                default: section = nil
                }
                continue
            }

            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: eq)...]
            switch key {
            case "numpoints": sizes = integers(in: value).filter { $0 > 0 }
            case "pointlist": points = pairs(from: integers(in: value))
            default: continue
            }
        }
        flush()
        return result
    }

    static func signedArea(_ poly: [CGPoint]) -> CGFloat {
        guard poly.count >= 3 else { return 0 }
        var area: CGFloat = 0
        for i in 0..<poly.count {
            let p = poly[i], q = poly[(i + 1) % poly.count]
            area += p.x * q.y - q.x * p.y
        }
        return area / 2
    }

    // MARK: Private

    private static func integers<S: StringProtocol>(in s: S) -> [Int] {
        var out: [Int] = []
        var cur = ""
        for ch in s {
            if ch == "-" || ch.isNumber { cur.append(ch) }
            else { if let n = Int(cur) { out.append(n) }; cur = "" }
        }
        if let n = Int(cur) { out.append(n) }
        return out
    }

    private static func pairs(from ints: [Int]) -> [CGPoint] {
        var pts: [CGPoint] = []
        var i = 0
        while i + 1 < ints.count {   // an odd trailing integer is discarded
            pts.append(CGPoint(x: ints[i], y: ints[i + 1]))
            i += 2
        }
        return pts
    }

    private static func slice(points: [CGPoint], sizes: [Int]) -> [[CGPoint]] {
        var polys: [[CGPoint]] = []
        var idx = 0
        for size in sizes {
            guard size <= points.count - idx else { break } // incomplete: reject; subtraction avoids idx+size overflow
            let poly = Array(points[idx..<idx + size])
            idx += size
            if poly.count >= 3 && abs(signedArea(poly)) >= 0.5 { polys.append(poly) }
        }
        return polys
    }
}
