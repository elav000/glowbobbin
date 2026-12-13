import CoreGraphics

enum PlaylistButton: CaseIterable {
    case add, rem, sel, misc          // left cluster
    case list                          // right cluster
    case prev, play, pause, stop, next, eject   // mini-transport
}

/// Hit-rects for the playlist bottom-bar controls. The coded (default) skin
/// uses an evenly-spaced layout defined here; the classic `.wsz` skin's rects
/// are measured from `pledit.bmp` (see Task 8) — until then it mirrors coded.
enum PlaylistBottomBarLayout {
    // Coded-skin metrics.
    private static let clusterW: CGFloat = 26
    private static let clusterH: CGFloat = 13
    private static let clusterGap: CGFloat = 3
    private static let leftInset: CGFloat = 8
    private static let rightInset: CGFloat = 8
    private static let listW: CGFloat = 30
    private static let miniW: CGFloat = 11
    private static let miniH: CGFloat = 11
    private static let miniGap: CGFloat = 1
    private static let miniToList: CGFloat = 6

    static func rect(for button: PlaylistButton, bottomRect b: CGRect, classic: Bool) -> CGRect? {
        if classic {
            let y = b.minY                      // sprite-relative offsets below
            switch button {
            // Transcribed from Webamp's playlist-window.css: the cluster
            // buttons sit at bottom:12px inside the 38px bar (so 8px down from
            // its top) at x = 14/43/72/101, and LIST is 22 wide at right:22.
            case .add:  return CGRect(x: b.minX + 14, y: y + 8, width: 22, height: 18)
            case .rem:  return CGRect(x: b.minX + 43, y: y + 8, width: 22, height: 18)
            case .sel:  return CGRect(x: b.minX + 72, y: y + 8, width: 22, height: 18)
            case .misc: return CGRect(x: b.minX + 101, y: y + 8, width: 22, height: 18)
            case .list: return CGRect(x: b.maxX - 44, y: y + 8, width: 22, height: 18)
            case .prev, .play, .pause, .stop, .next, .eject:
                let order: [PlaylistButton] = [.prev, .play, .pause, .stop, .next, .eject]
                let i = order.firstIndex(of: button)!
                // transport sits just left of LIST in plBottomRight
                let x = b.maxX - 47 - 8 - CGFloat(order.count - i) * 8
                return CGRect(x: x, y: y + 20, width: 8, height: 8)
            }
        }
        // Coded-skin layout.
        let buttonY = b.minY + 20
        let miniY = b.minY + 22

        switch button {
        case .add, .rem, .sel, .misc:
            let order: [PlaylistButton] = [.add, .rem, .sel, .misc]
            let i = order.firstIndex(of: button)!
            let x = b.minX + leftInset + CGFloat(i) * (clusterW + clusterGap)
            return CGRect(x: x, y: buttonY, width: clusterW, height: clusterH)

        case .list:
            return CGRect(x: b.maxX - rightInset - listW, y: buttonY, width: listW, height: clusterH)

        case .prev, .play, .pause, .stop, .next, .eject:
            let order: [PlaylistButton] = [.prev, .play, .pause, .stop, .next, .eject]
            let i = order.firstIndex(of: button)!
            let groupW = CGFloat(order.count) * miniW + CGFloat(order.count - 1) * miniGap
            let groupMaxX = b.maxX - rightInset - listW - miniToList
            let groupMinX = groupMaxX - groupW
            let x = groupMinX + CGFloat(i) * (miniW + miniGap)
            return CGRect(x: x, y: miniY, width: miniW, height: miniH)
        }
    }
}
