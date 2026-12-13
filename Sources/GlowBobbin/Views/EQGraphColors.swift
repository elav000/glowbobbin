import CoreGraphics

/// Maps a normalized EQ gain (0 = −12 dB … 1 = +12 dB) to an index into a
/// skin's 19-color EQ line palette (0 = curve bottom … 18 = curve top).
enum EQGraphColors {
    static let count = 19

    static func index(forNormalized n: CGFloat) -> Int {
        let clamped = min(1, max(0, n))
        let i = Int((clamped * CGFloat(count - 1)).rounded())
        return min(count - 1, max(0, i))
    }
}
