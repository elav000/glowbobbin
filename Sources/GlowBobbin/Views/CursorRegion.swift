import CoreGraphics

enum WindowKind { case main, equalizer, playlist }

/// Pure map from a point (flipped, top-left, base coords) + window + current
/// size + shade state to a Winamp cursor role. Evaluates the most-specific
/// rects first so a button beats the titlebar/bottom-bar band it sits in.
enum CursorRegion {
    static func name(at p: CGPoint, window: WindowKind, size: CGSize, shaded: Bool) -> CursorName {
        switch window {
        case .main:      return shaded ? mainShade(p) : main(p)
        case .equalizer: return shaded ? eqShade(p) : eq(p)
        case .playlist:  return shaded ? playlistShade(p, size) : playlist(p, size)
        }
    }

    private static func main(_ p: CGPoint) -> CursorName {
        if Layout.closeButton.contains(p) { return .close }
        if Layout.minimizeButton.contains(p) { return .min }
        if Layout.shadeButton.contains(p) { return .winbut }
        if Layout.titlebar.contains(p) { return .titlebar }
        if Layout.posBar.contains(p) { return .posbar }
        if Layout.volumeBar.contains(p) || Layout.balanceBar.contains(p) { return .volbal }
        if Layout.songTitle.contains(p) { return .songname }
        return .normal
    }

    private static func mainShade(_ p: CGPoint) -> CursorName {
        if Layout.mainShadePosBar.contains(p) { return .wsposbar }
        return .wsnormal
    }

    private static func eq(_ p: CGPoint) -> CursorName {
        if Layout.eqCloseButton.contains(p) { return .eqclose }
        if eqSliderArea(p) { return .eqslid }
        if Layout.eqTitlebar.contains(p) { return .eqtitle }
        return .eqnormal
    }

    private static func eqShade(_ p: CGPoint) -> CursorName {
        if Layout.eqCloseButton.contains(p) { return .eqclose }
        return .eqtitle
    }

    private static func eqSliderArea(_ p: CGPoint) -> Bool {
        let w = Layout.eqBandBackgroundSize.width, h = Layout.eqBandBackgroundSize.height
        let top = Layout.eqBandTop
        guard p.y >= top, p.y <= top + h else { return false }
        if p.x >= Layout.eqPreampX && p.x <= Layout.eqPreampX + w { return true }
        for x in Layout.eqBandX where p.x >= x && p.x <= x + w { return true }
        return false
    }

    private static func playlist(_ p: CGPoint, _ size: CGSize) -> CursorName {
        if Layout.playlistCloseButton(width: size.width).contains(p) { return .pclose }
        if resizeGrip(size).contains(p) { return .psize }
        if scrollColumn(size).contains(p) { return .pvscroll }
        if p.y <= Layout.playlistTitleHeight { return .ptbar }
        return .pnormal
    }

    private static func playlistShade(_ p: CGPoint, _ size: CGSize) -> CursorName {
        if Layout.shadeCloseButton.contains(p) { return .pclose }
        if Layout.shadeRestoreButton.contains(p) { return .pwinbut }   // windowshade toggle
        if resizeGrip(size).contains(p) { return .pwssize }
        return .pwsnorm
    }

    private static func resizeGrip(_ size: CGSize) -> CGRect {
        let s = Layout.playlistResizeGripSize
        return CGRect(x: size.width - s, y: size.height - s, width: s, height: s)
    }

    private static func scrollColumn(_ size: CGSize) -> CGRect {
        // Right border column of the list body (between title and bottom bar).
        CGRect(x: size.width - Layout.playlistBorder, y: Layout.playlistTitleHeight,
               width: Layout.playlistBorder,
               height: size.height - Layout.playlistTitleHeight - Layout.playlistBottomHeight)
    }
}
