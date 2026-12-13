import CoreGraphics

/// Builds a single `CGPath` whose non-zero fill is the UNION of the given
/// polygons. Each polygon's winding is normalized to a common orientation so
/// nested/overlapping polygons union (Winamp `RGN_OR`) instead of cancelling.
/// Points are used as-is (consuming views are flipped, top-left origin).
///
/// This is deliberately non-zero, not even-odd: even-odd would turn nested
/// rectangles (rounded corners) into concentric rings.
enum RegionPath {
    static func path(from polygons: [[CGPoint]]) -> CGPath {
        let path = CGMutablePath()
        for poly in polygons where poly.count >= 3 {
            let oriented = RegionParser.signedArea(poly) < 0 ? Array(poly.reversed()) : poly
            path.move(to: oriented[0])
            for p in oriented.dropFirst() { path.addLine(to: p) }
            path.closeSubpath()
        }
        return path
    }
}
