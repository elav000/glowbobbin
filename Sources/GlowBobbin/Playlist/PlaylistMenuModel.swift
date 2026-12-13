import CoreGraphics

/// The five classic playlist bottom-bar menus.
enum PlaylistMenuKind: CaseIterable {
    case add, rem, sel, misc, list
}

/// Every entry the classic `pledit.bmp` menus can show. The order of
/// `PlaylistMenuKind.items` is the on-screen order (top to bottom) used by
/// Winamp/Webamp, which is *not* the order the tiles appear in the bitmap.
enum PlaylistMenuAction {
    case addURL, addDir, addFile
    case removeMisc, removeAll, crop, removeSelected
    case invertSelection, selectZero, selectAll
    case sortList, fileInfo, miscOptions
    case newList, saveList, loadList

    /// Label used by the code-drawn default skin, which has no menu sprites.
    var label: String {
        switch self {
        case .addURL:          return "Add URL"
        case .addDir:          return "Add Dir\u{2026}"
        case .addFile:         return "Add File\u{2026}"
        case .removeMisc:      return "Remove Missing"
        case .removeAll:       return "Remove All"
        case .crop:            return "Crop"
        case .removeSelected:  return "Remove Selected"
        case .invertSelection: return "Invert Selection"
        case .selectZero:      return "Select None"
        case .selectAll:       return "Select All"
        case .sortList:        return "Sort List"
        case .fileInfo:        return "File Info"
        case .miscOptions:     return "Misc Options"
        case .newList:         return "New List"
        case .saveList:        return "Save List\u{2026}"
        case .loadList:        return "Load List\u{2026}"
        }
    }
}

extension PlaylistMenuKind {
    var items: [PlaylistMenuAction] {
        switch self {
        case .add:  return [.addURL, .addDir, .addFile]
        case .rem:  return [.removeMisc, .removeAll, .crop, .removeSelected]
        case .sel:  return [.invertSelection, .selectZero, .selectAll]
        case .misc: return [.sortList, .fileInfo, .miscOptions]
        case .list: return [.newList, .saveList, .loadList]
        }
    }

    /// The bottom-bar button this menu hangs off.
    var button: PlaylistButton {
        switch self {
        case .add: return .add
        case .rem: return .rem
        case .sel: return .sel
        case .misc: return .misc
        case .list: return .list
        }
    }

    init?(button: PlaylistButton) {
        switch button {
        case .add: self = .add
        case .rem: self = .rem
        case .sel: self = .sel
        case .misc: self = .misc
        case .list: self = .list
        default: return nil
        }
    }
}

/// Tile metrics for one skin flavor. Classic values are the `pledit.bmp` sprite
/// sizes; the coded skin uses a wider panel because it draws text labels.
struct PlaylistMenuMetrics {
    let itemWidth: CGFloat
    let itemHeight: CGFloat
    let barWidth: CGFloat

    static let classic = PlaylistMenuMetrics(itemWidth: 22, itemHeight: 18, barWidth: 3)
    static let coded = PlaylistMenuMetrics(itemWidth: 104, itemHeight: 14, barWidth: 3)
}

/// Pure geometry for the popup menus. The stack grows *upward* from the button
/// (the buttons live on the bottom bar), matching Winamp: the last item sits on
/// the button itself and the accent bar runs down the left edge.
enum PlaylistMenuGeometry {
    static func menuRect(anchor: CGRect, itemCount: Int,
                         metrics: PlaylistMenuMetrics, bounds: CGRect) -> CGRect {
        let height = CGFloat(itemCount) * metrics.itemHeight
        let minX = bounds.minX + metrics.barWidth      // leave room for the bar
        let maxX = bounds.maxX - metrics.itemWidth
        let x = max(minX, min(anchor.minX, max(minX, maxX)))
        return CGRect(x: x, y: anchor.maxY - height, width: metrics.itemWidth, height: height)
    }

    static func barRect(menu: CGRect, metrics: PlaylistMenuMetrics) -> CGRect {
        CGRect(x: menu.minX - metrics.barWidth, y: menu.minY,
               width: metrics.barWidth, height: menu.height)
    }

    static func itemRect(_ index: Int, menu: CGRect, metrics: PlaylistMenuMetrics) -> CGRect {
        CGRect(x: menu.minX, y: menu.minY + CGFloat(index) * metrics.itemHeight,
               width: metrics.itemWidth, height: metrics.itemHeight)
    }

    /// Index of the item under `point`, or nil when the point is outside the
    /// menu (the accent bar is not a hit target, matching Winamp).
    static func itemIndex(at point: CGPoint, menu: CGRect,
                          metrics: PlaylistMenuMetrics, itemCount: Int) -> Int? {
        guard menu.contains(point), metrics.itemHeight > 0 else { return nil }
        let index = Int((point.y - menu.minY) / metrics.itemHeight)
        return (index >= 0 && index < itemCount) ? index : nil
    }
}
