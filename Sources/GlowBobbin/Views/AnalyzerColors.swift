import Foundation

/// Maps a spectrum-analyzer bar row to a `viscolor.txt` palette index.
///
/// Winamp's `viscolor.txt` defines the 16 analyzer colors at indices 2…17 with
/// **index 2 = the TOP of the bar and index 17 = the BOTTOM** (confirmed by the
/// inline comments in the original base skin and other skins: `color 2 = top of
/// spec` … `color 17 = bottom of spec`). So the bottom row (0) maps to index 17
/// and the top row maps to index 2.
enum AnalyzerColors {
    /// Number of gradient colors (palette indices 2…17).
    static let count = 16

    /// Palette index (2…17) for a bar `row`, where row 0 is the bottom.
    static func index(forRow row: Int, rowCount: Int) -> Int {
        let rows = max(1, rowCount)
        let g = min(count - 1, max(0, row) * count / rows)   // 0 (bottom) … 15 (top)
        return 2 + (count - 1 - g)                           // 17 (bottom) … 2 (top)
    }
}
