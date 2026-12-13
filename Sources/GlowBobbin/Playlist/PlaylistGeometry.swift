import CoreGraphics

/// Clamps and snaps a proposed playlist window size to the authentic Winamp
/// grid: width in 25px steps (min 275), height in 29px steps (min 116).
enum PlaylistGeometry {
    static func snappedSize(width: CGFloat, height: CGFloat) -> CGSize {
        CGSize(
            width: snap(width, min: Layout.playlistMinWidth, step: Layout.playlistWidthStep),
            height: snap(height, min: Layout.playlistMinHeight, step: Layout.playlistHeightStep)
        )
    }

    static func snappedPhysicalSize(width: CGFloat, height: CGFloat, scale: CGFloat) -> CGSize {
        let logical = snappedSize(width: width / scale, height: height / scale)
        return CGSize(width: logical.width * scale, height: logical.height * scale)
    }

    private static func snap(_ value: CGFloat, min minValue: CGFloat, step: CGFloat) -> CGFloat {
        guard value > minValue else { return minValue }
        let steps = ((value - minValue) / step).rounded()
        return minValue + steps * step
    }

    // MARK: Drag-to-reorder

    /// Largest auto-scroll step (in rows) applied per drag event at the edges.
    static let autoScrollMaxStep: CGFloat = 3

    /// The insertion point (0...count) for a drop at `y` in flipped view
    /// coordinates: snaps to the nearest row *boundary*, not the nearest row,
    /// so the indicator sits between rows.
    static func dropIndex(atY y: CGFloat, bodyMinY: CGFloat, rowHeight: CGFloat,
                          scrollRow: CGFloat, count: Int) -> Int {
        guard count > 0, rowHeight > 0 else { return 0 }
        let boundary = scrollRow + (y - bodyMinY) / rowHeight
        return max(0, min(count, Int(boundary.rounded())))
    }

    /// Rows to scroll while dragging near an edge: negative scrolls up, positive
    /// down, zero away from the edges. Ramps with how deep into the `zone` the
    /// pointer is and saturates at `autoScrollMaxStep`.
    static func autoScrollStep(atY y: CGFloat, bodyMinY: CGFloat, bodyMaxY: CGFloat,
                               zone: CGFloat) -> CGFloat {
        guard zone > 0 else { return 0 }
        if y < bodyMinY + zone {
            let depth = (bodyMinY + zone - y) / zone
            return -min(autoScrollMaxStep, depth * autoScrollMaxStep)
        }
        if y > bodyMaxY - zone {
            let depth = (y - (bodyMaxY - zone)) / zone
            return min(autoScrollMaxStep, depth * autoScrollMaxStep)
        }
        return 0
    }

    // MARK: Scrollbar

    /// Classic scrollbar metrics: an 8x18 handle riding a track that spans the
    /// track-list body, sitting in the 20px right tile 7px from the edge
    /// (Webamp: handle 8x18, track height = playlistHeight - 58).
    static let scrollBarWidth: CGFloat = 8
    static let scrollHandleHeight: CGFloat = 18
    static let scrollBarRightInset: CGFloat = 7

    static func scrollBarRect(bounds: CGRect) -> CGRect {
        CGRect(x: bounds.maxX - scrollBarRightInset - scrollBarWidth,
               y: bounds.minY + Layout.playlistTitleHeight,
               width: scrollBarWidth,
               height: bounds.height - Layout.playlistTitleHeight - Layout.playlistBottomHeight)
    }

    /// How far the handle can travel; zero when the whole list already fits.
    static func handleTravel(track: CGRect) -> CGFloat {
        max(0, track.height - scrollHandleHeight)
    }

    static func scrollHandleRect(track: CGRect, scrollRow: CGFloat, maxScroll: CGFloat) -> CGRect {
        let fraction = maxScroll > 0 ? max(0, min(1, scrollRow / maxScroll)) : 0
        return CGRect(x: track.minX,
                      y: track.minY + fraction * handleTravel(track: track),
                      width: scrollBarWidth, height: scrollHandleHeight)
    }

    /// Inverse of `scrollHandleRect`: the scroll row for a handle whose top is
    /// at `y`, clamped to 0...maxScroll.
    static func scrollRow(forHandleTop y: CGFloat, track: CGRect, maxScroll: CGFloat) -> CGFloat {
        let travel = handleTravel(track: track)
        guard travel > 0, maxScroll > 0 else { return 0 }
        let fraction = max(0, min(1, (y - track.minY) / travel))
        return fraction * maxScroll
    }
}
