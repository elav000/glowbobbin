import AppKit

/// The playlist window: a scrollable, green-on-black track list with the
/// classic frame, plus drag-and-drop of folders / playlist files and a small
/// row of add/remove controls along the bottom.
final class PlaylistView: SkinDragView {
    var displayScale: CGFloat = 1
    weak var skin: Skin?
    weak var controller: PlayerController?

    var onPlayIndex: ((Int) -> Void)?
    var onDropURLs: (([URL]) -> Void)?
    var onAddDir: (() -> Void)?
    var onAddFiles: (() -> Void)?
    var onClose: (() -> Void)?
    /// Called once when a resize drag on the bottom-right grip finishes.
    var onResizeEnd: (() -> Void)?

    /// New callbacks: Save/Load/Eject only (wired by AppDelegate in Task 7).
    /// The EXISTING onAddDir / onAddFiles are reused by the ADD menu (do not
    /// re-declare them). onRemoveSelected / onClear were deleted above.
    var onSaveList: (() -> Void)?
    var onLoadList: (() -> Void)?
    var onEject: (() -> Void)?

    /// Clear the row selection and repaint (called by AppDelegate after a
    /// successful Load List, which replaces the whole list).
    func clearSelection() { selection.clear(); needsDisplay = true }

    /// Read-only view of the view-local selection (used by tests).
    var selectedRows: Set<Int> { selection.indices }

    /// Render-hook only: stage a reorder drag so `GLOWBOBBIN_DROP_PREVIEW` can
    /// capture the drop indicator offscreen. Spec is `rows@destination`, e.g.
    /// `"0,1@3"` selects rows 0-1 and parks the indicator before row 3.
    func debugPreviewDrop(_ spec: String) {
        let parts = spec.split(separator: "@")
        guard let rowSpec = parts.first else { return }
        selection.clear()
        for row in rowSpec.split(separator: ",").compactMap({ Int($0) }) { selection.toggle(row) }
        dropIndex = parts.count > 1 ? Int(parts[1]) : nil
        isReorderDragging = dropIndex != nil
        needsDisplay = true
    }

    /// Render-hook only: open a bottom-bar menu so `GLOWBOBBIN_MENU_PREVIEW` can
    /// capture it offscreen. Spec is `kind[@hoveredIndex]`, e.g. `"rem@1"`.
    func debugPreviewMenu(_ spec: String) {
        let parts = spec.split(separator: "@")
        let kinds: [String: PlaylistMenuKind] = [
            "add": .add, "rem": .rem, "sel": .sel, "misc": .misc, "list": .list
        ]
        guard let name = parts.first, let kind = kinds[name.lowercased()],
              let anchor = buttonRect(kind.button) else { return }
        openMenu = kind
        openMenuRect = PlaylistMenuGeometry.menuRect(
            anchor: anchor, itemCount: kind.items.count, metrics: menuMetrics(for: kind), bounds: bounds)
        hoveredMenuItem = parts.count > 1 ? Int(parts[1]) : nil
        needsDisplay = true
    }

    /// Render-hook only: park the scroll position so `GLOWBOBBIN_SCROLL` can
    /// capture the scrollbar handle partway down a long list.
    func debugPreviewScroll(_ row: CGFloat) {
        scrollRow = max(0, min(maxScroll, row))
        needsDisplay = true
    }

    /// Collapsed window-shade mode.
    var shaded = false

    override var isShadedForCursor: Bool { shaded }

    private var selection = PlaylistSelection()
    private var scrollRow: CGFloat = 0
    private let rowHeight = Layout.playlistRowHeight

    private var isResizing = false
    private var resizeStartFrame: CGRect = .zero
    private var resizeStartMouseScreen: CGPoint = .zero

    /// Drag-to-reorder state. A press on a row only *arms* a drag; it becomes a
    /// real reorder once the pointer clears `reorderDragThreshold`, so ordinary
    /// clicks still select.
    private static let reorderDragThreshold: CGFloat = 3
    private var armedDragRow: Int?
    private var dragStartPoint: CGPoint = .zero
    private var lastDragPoint: CGPoint = .zero
    private var isReorderDragging = false
    /// Insertion point (0...count) the drop indicator is drawn at.
    private var dropIndex: Int?
    /// A plain click on an already-selected row defers collapsing the selection
    /// to mouse-up, so dragging a multi-row selection keeps the whole group.
    private var deferredSingleSelectRow: Int?
    private var autoScrollTimer: Timer?

    /// Scrollbar drag state; `scrollGrabOffset` keeps the handle under the same
    /// point of the pointer it was grabbed at.
    private var isDraggingScrollHandle = false
    private var scrollGrabOffset: CGFloat = 0

    /// Open bottom-bar popup menu, its rect, and the highlighted item.
    private var openMenu: PlaylistMenuKind?
    private var openMenuRect: CGRect = .zero
    private var hoveredMenuItem: Int?

    /// Bottom-right corner hit region (view/flipped coords) that starts a resize.
    private var resizeGripRect: CGRect {
        let s = Layout.playlistResizeGripSize
        return CGRect(x: bounds.width - s, y: bounds.height - s, width: s, height: s)
    }

    /// The cluster whose menu is currently open (draws depressed), if any.
    private var pressedButton: PlaylistButton?

    /// Cheap once-per-call classic check. Cache it in a local before any loop
    /// over `PlaylistButton.allCases` — do NOT call `skin?.image(...)` per
    /// button (that re-crops the sprite 11× per event/redraw).
    private var isClassicSkin: Bool { skin?.image(.playlistBottomLeft) != nil }

    private func buttonRect(_ b: PlaylistButton) -> CGRect? {
        PlaylistBottomBarLayout.rect(for: b, bottomRect: bottomRect, classic: isClassicSkin)
    }

    private static let clusterLabels: [PlaylistButton: String] = [
        .add: "ADD", .rem: "REM", .sel: "SEL", .misc: "MISC", .list: "LIST"
    ]
    private static let transportGlyphs: [PlaylistButton: String] = [
        .prev: "|◀", .play: "▶", .pause: "II", .stop: "■", .next: "▶|", .eject: "⏏"
    ]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) unused") }

    private var titleRect: CGRect { CGRect(x: 0, y: 0, width: bounds.width, height: Layout.playlistTitleHeight) }
    private var closeButtonRect: CGRect { Layout.playlistCloseButton(width: bounds.width) }
    private var bottomRect: CGRect {
        CGRect(x: 0, y: bounds.height - Layout.playlistBottomHeight, width: bounds.width, height: Layout.playlistBottomHeight)
    }
    private var bodyRect: CGRect {
        CGRect(x: Layout.playlistBorder,
               y: Layout.playlistTitleHeight,
               width: bounds.width - Layout.playlistBorder - Layout.playlistRightBorder,
               height: bounds.height - Layout.playlistTitleHeight - Layout.playlistBottomHeight)
    }
    private var visibleRowCount: Int { Int(bodyRect.height / rowHeight) }

    // MARK: Scrollbar

    private var maxScroll: CGFloat {
        max(0, CGFloat((controller?.playlist.count ?? 0) - visibleRowCount))
    }
    private var scrollTrackRect: CGRect { PlaylistGeometry.scrollBarRect(bounds: bounds) }
    private var scrollHandleRect: CGRect {
        PlaylistGeometry.scrollHandleRect(track: scrollTrackRect, scrollRow: scrollRow,
                                          maxScroll: maxScroll)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let skin, let controller else { return }
        NSGraphicsContext.current?.imageInterpolation = .none
        let active = window?.isKeyWindow ?? true

        if shaded {
            drawShade(skin, active: active)
            return
        }

        drawFrame(skin, active: active)
        drawTrackList(skin, controller)
        drawScrollBar(skin)
        drawBottomBar(skin, controller)
        drawOpenMenu(skin)
    }

    /// The handle only appears when there is something to scroll, matching
    /// Winamp (Webamp disables it when all tracks are visible).
    private func drawScrollBar(_ skin: Skin) {
        guard maxScroll > 0 else { return }
        let handle = scrollHandleRect
        if let sprite = skin.image(.playlistScrollHandle(pressed: isDraggingScrollHandle)) {
            sprite.draw(in: handle)
            return
        }
        let colors = skin.playlistColors
        (isDraggingScrollHandle ? colors.currentText : colors.normalText).setFill()
        handle.fill()
    }

    /// The popup menu overlays everything else, so it draws last. Classic skins
    /// use the `pledit.bmp` tiles; the coded skin has none, so it draws a
    /// labelled panel in the same geometry.
    private func drawOpenMenu(_ skin: Skin) {
        guard let openMenu, !openMenuRect.isEmpty else { return }
        let metrics = menuMetrics(for: openMenu)
        let items = openMenu.items
        let bar = PlaylistMenuGeometry.barRect(menu: openMenuRect, metrics: metrics)

        if let barImage = skin.image(.playlistMenuBar(openMenu)) {
            barImage.draw(in: bar)
            for (i, action) in items.enumerated() {
                let r = PlaylistMenuGeometry.itemRect(i, menu: openMenuRect, metrics: metrics)
                skin.image(.playlistMenuItem(action, highlighted: hoveredMenuItem == i))?.draw(in: r)
            }
            return
        }
        drawCodedMenu(skin, items: items, bar: bar)
    }

    private func drawCodedMenu(_ skin: Skin, items: [PlaylistMenuAction], bar: CGRect) {
        let metrics = PlaylistMenuMetrics.coded
        let colors = skin.playlistColors

        NSColor(white: 0.10, alpha: 1).setFill()
        openMenuRect.fill()
        colors.normalText.setFill()
        bar.fill()
        NSColor(white: 0.35, alpha: 1).setStroke()
        NSBezierPath(rect: openMenuRect.insetBy(dx: 0.5, dy: 0.5)).stroke()

        let font = NSFont(name: "Monaco", size: 9) ?? .monospacedSystemFont(ofSize: 9, weight: .regular)
        for (i, action) in items.enumerated() {
            let r = PlaylistMenuGeometry.itemRect(i, menu: openMenuRect, metrics: metrics)
            if hoveredMenuItem == i {
                colors.selectedBackground.setFill()
                r.fill()
            }
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: hoveredMenuItem == i ? colors.currentText : colors.normalText
            ]
            (action.label as NSString).draw(at: NSPoint(x: r.minX + 5, y: r.minY + 2), withAttributes: attrs)
        }
    }

    private func drawShade(_ skin: Skin, active: Bool) {
        let strip = CGRect(x: 0, y: 0, width: bounds.width, height: Layout.shadeHeight)
        tileHorizontally(skin.image(.playlistShadeBackground), in: strip)

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 8, weight: .bold),
            .foregroundColor: active ? NSColor.white : NSColor(white: 0.7, alpha: 1)
        ]
        let count = controller?.playlist.count ?? 0
        let title = "GLOWBOBBIN  \u{2022}  \(count) track\(count == 1 ? "" : "s")" as NSString
        let size = title.size(withAttributes: attrs)
        title.draw(at: NSPoint(x: 8, y: (Layout.shadeHeight - size.height) / 2 + 1), withAttributes: attrs)

        skin.image(.shadeRestore(pressed: false))?.draw(in: Layout.shadeRestoreButton)
        skin.image(.buttonClose(pressed: false))?.draw(in: Layout.shadeCloseButton)
    }

    private func drawFrame(_ skin: Skin, active: Bool) {
        // Paint the complete area between the title and bottom bars first.
        // The list body stops before the scrollbar border, and some skins have
        // a narrower right tile than that border; filling only bodyRect leaves
        // a transparent strip showing the desktop beside the scrollbar.
        skin.playlistColors.background.setFill()
        CGRect(x: 0, y: Layout.playlistTitleHeight, width: bounds.width,
               height: bounds.height - Layout.playlistTitleHeight - Layout.playlistBottomHeight).fill()

        // Side borders
        tileVertically(skin.image(.playlistLeftTile),
                       in: CGRect(x: 0, y: Layout.playlistTitleHeight, width: Layout.playlistBorder, height: bodyRect.height))
        tileVertically(skin.image(.playlistRightTile),
                       in: CGRect(x: bounds.width - Layout.playlistBorder, y: Layout.playlistTitleHeight,
                                  width: Layout.playlistBorder, height: bodyRect.height))

        // Title bar: fill with the top tile, cap with left/right corners, and
        // drop the centered title sprite (which carries the skin's own title
        // text) in the middle — mirrors Winamp's playlist title composition.
        let titleWidth: CGFloat = 100
        tileHorizontally(skin.image(.playlistTopTile(active: active)), in: titleRect)
        skin.image(.playlistTopLeft(active: active))?
            .draw(in: CGRect(x: 0, y: 0, width: 25, height: Layout.playlistTitleHeight))
        skin.image(.playlistTopRight(active: active))?
            .draw(in: CGRect(x: bounds.width - 25, y: 0, width: 25, height: Layout.playlistTitleHeight))
        skin.image(active ? .playlistTitleActive : .playlistTitleInactive)?
            .draw(in: CGRect(x: (bounds.width - titleWidth) / 2, y: 0,
                             width: titleWidth, height: Layout.playlistTitleHeight))

        // Bottom bar background: classic skins compose their corner sprites
        // (cluster + transport buttons are baked into them); the coded skin
        // keeps a plain tile and draws coded buttons in drawBottomBar.
        if isClassicSkin, let bl = skin.image(.playlistBottomLeft), let br = skin.image(.playlistBottomRight) {
            let midW = bounds.width - bl.size.width - br.size.width
            if midW > 0 {
                tileHorizontally(skin.image(.playlistBottomTile),
                                 in: CGRect(x: bl.size.width, y: bottomRect.minY, width: midW, height: bottomRect.height))
            }
            bl.draw(in: CGRect(x: 0, y: bottomRect.minY, width: bl.size.width, height: bottomRect.height))
            br.draw(in: CGRect(x: bounds.width - br.size.width, y: bottomRect.minY, width: br.size.width, height: bottomRect.height))
        } else {
            tileHorizontally(skin.image(.playlistBottomTile), in: bottomRect)
        }
        drawResizeGrip()
        skin.image(.playlistCloseButton(pressed: false))?.draw(in: closeButtonRect)

        // Inset bevel around the body
        NSColor.black.setStroke()
        NSBezierPath(rect: bodyRect.insetBy(dx: 0.5, dy: 0.5)).stroke()
    }

    /// Three diagonal notch lines in the bottom-right corner, for skins that
    /// have no resize-handle sprite (e.g. the coded default skin).
    private func drawResizeGrip() {
        let r = resizeGripRect
        NSColor(white: 0.55, alpha: 1).setStroke()
        let path = NSBezierPath()
        path.lineWidth = 1
        for offset in stride(from: CGFloat(3), through: r.width - 1, by: 4) {
            path.move(to: NSPoint(x: r.maxX - offset, y: r.maxY - 1))
            path.line(to: NSPoint(x: r.maxX - 1, y: r.maxY - offset))
        }
        path.stroke()
    }

    private func drawTrackList(_ skin: Skin, _ controller: PlayerController) {
        let tracks = controller.playlist.tracks
        guard !tracks.isEmpty else { return }
        scrollRow = max(0, min(maxScroll, scrollRow))   // list may have shrunk
        let colors = skin.playlistColors
        let font = NSFont(name: "Monaco", size: 9) ?? .monospacedSystemFont(ofSize: 9, weight: .regular)
        let current = controller.playlist.currentIndex

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: bodyRect).setClip()

        let first = Int(scrollRow)
        for i in first..<min(tracks.count, first + visibleRowCount + 1) {
            let y = bodyRect.minY + (CGFloat(i) - scrollRow) * rowHeight
            let rowRect = CGRect(x: bodyRect.minX, y: y, width: bodyRect.width, height: rowHeight)

            if selection.contains(i) {
                colors.selectedBackground.setFill()
                rowRect.fill()
            }
            let color = (i == current) ? colors.currentText : colors.normalText
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            let text = "\(i + 1). \(tracks[i].displayTitle)" as NSString
            text.draw(at: NSPoint(x: rowRect.minX + 3, y: rowRect.minY + 1), withAttributes: attrs)
        }
        drawDropIndicator(colors)
        NSGraphicsContext.restoreGraphicsState()
    }

    /// The horizontal insertion line shown between rows while reordering.
    private func drawDropIndicator(_ colors: PlaylistColors) {
        guard isReorderDragging, let dropIndex else { return }
        let raw = bodyRect.minY + (CGFloat(dropIndex) - scrollRow) * rowHeight
        let y = max(bodyRect.minY + 1, min(bodyRect.maxY - 1, raw))
        let line = NSBezierPath()
        line.move(to: NSPoint(x: bodyRect.minX, y: y))
        line.line(to: NSPoint(x: bodyRect.maxX, y: y))
        line.lineWidth = 2
        colors.currentText.setStroke()
        line.stroke()
    }

    private func drawBottomBar(_ skin: Skin, _ controller: PlayerController) {
        let classic = isClassicSkin              // compute once (avoids re-cropping)

        // The "N tracks" + total-time readout is only drawn on the coded skin,
        // which has empty space for it. Classic `.wsz` skins bake their own
        // buttons and time readout into the bottom-bar sprite, so drawing this
        // text there would overlap the ADD/REM/… buttons.
        if !classic {
            let count = controller.playlist.count
            let total = controller.playlist.tracks.reduce(0.0) { $0 + ($1.duration ?? 0) }
            let infoAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont(name: "Monaco", size: 9) ?? .monospacedSystemFont(ofSize: 9, weight: .regular),
                .foregroundColor: skin.playlistColors.normalText
            ]
            let info = "\(count) track\(count == 1 ? "" : "s")" as NSString
            info.draw(at: NSPoint(x: 10, y: bottomRect.minY + 6), withAttributes: infoAttrs)
            let time = formatTime(total) as NSString
            let tsize = time.size(withAttributes: infoAttrs)
            time.draw(at: NSPoint(x: bounds.width - 10 - tsize.width, y: bottomRect.minY + 6), withAttributes: infoAttrs)
            drawCodedClusters()
        } else {
            drawClassicPressedOverlay()
        }
    }

    private func drawCodedClusters() {
        for (button, label) in PlaylistView.clusterLabels {
            guard let r = buttonRect(button) else { continue }
            drawCodedButton(label: label, in: r, pressed: pressedButton == button)
        }
        for (button, glyph) in PlaylistView.transportGlyphs {
            guard let r = buttonRect(button) else { continue }
            drawCodedButton(label: glyph, in: r, pressed: pressedButton == button)
        }
    }

    private func drawCodedButton(label: String, in rect: CGRect, pressed: Bool) {
        (pressed ? NSColor(white: 0.18, alpha: 1) : NSColor(white: 0.28, alpha: 1)).setFill()
        rect.fill()
        NSColor(white: 0.5, alpha: 1).setStroke()
        NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5)).stroke()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 7, weight: .bold),
            .foregroundColor: NSColor(white: 0.9, alpha: 1)
        ]
        let s = label as NSString
        let size = s.size(withAttributes: attrs)
        s.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2),
               withAttributes: attrs)
    }

    private func drawClassicPressedOverlay() {
        guard let p = pressedButton, let r = buttonRect(p) else { return }
        NSColor(white: 0, alpha: 0.28).setFill()
        r.fill()
    }

    // MARK: Tiling helpers

    private func tileHorizontally(_ image: NSImage?, in rect: CGRect) {
        guard let image, image.size.width > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: rect).setClip()
        var x = rect.minX
        while x < rect.maxX {
            image.draw(in: CGRect(x: x, y: rect.minY, width: image.size.width, height: rect.height))
            x += image.size.width
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func tileVertically(_ image: NSImage?, in rect: CGRect) {
        guard let image, image.size.height > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: rect).setClip()
        var y = rect.minY
        while y < rect.maxY {
            image.draw(in: CGRect(x: rect.minX, y: y, width: rect.width, height: image.size.height))
            y += image.size.height
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func formatTime(_ t: TimeInterval) -> String {
        guard t > 0 else { return "--:--" }
        let s = Int(t)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    // MARK: Hit testing

    override func isDraggable(at point: CGPoint) -> Bool {
        if shaded {
            if Layout.shadeRestoreButton.contains(point) { return false }
            if Layout.shadeCloseButton.contains(point) { return false }
            return true
        }
        if closeButtonRect.contains(point) { return false }
        if resizeGripRect.contains(point) { return false }
        if bodyRect.contains(point) { return false }
        if PlaylistButton.allCases.contains(where: { buttonRect($0)?.contains(point) ?? false }) { return false }
        return true
    }

    override func shadeToggleRegion() -> CGRect {
        shaded ? CGRect(x: 0, y: 0, width: 254, height: Layout.shadeHeight)
               : CGRect(x: 0, y: 0, width: 254, height: Layout.playlistTitleHeight)
    }

    private func rowIndex(at point: CGPoint) -> Int? {
        guard bodyRect.contains(point) else { return nil }
        let row = Int(scrollRow + (point.y - bodyRect.minY) / rowHeight)
        let count = controller?.playlist.count ?? 0
        return (row >= 0 && row < count) ? row : nil
    }

    // MARK: Mouse

    override var acceptsFirstResponder: Bool { !shaded }

    override func keyDown(with event: NSEvent) {
        // ↑/↓ move the selection; Return/Enter plays it; Delete removes it.
        if event.keyCode == 126 { moveSelection(by: -1); return }   // ↑
        if event.keyCode == 125 { moveSelection(by: 1);  return }   // ↓
        if event.keyCode == 36 || event.keyCode == 76 {
            if let row = selection.indices.min() { onPlayIndex?(row) }
            return
        }
        if (event.keyCode == 51 || event.keyCode == 117), !selection.indices.isEmpty {
            removeSelected()
            return
        }
        super.keyDown(with: event)
    }

    /// Move the single-selection cursor by `delta` and keep it on screen.
    private func moveSelection(by delta: Int) {
        guard let count = controller?.playlist.count, count > 0 else { return }
        let current = selection.anchor ?? selection.indices.min() ?? (delta > 0 ? -1 : count)
        let next = max(0, min(count - 1, current + delta))
        selection.selectSingle(next)
        let visible = max(1, Int(bodyRect.height / rowHeight))
        if CGFloat(next) < scrollRow { scrollRow = CGFloat(next) }
        else if next >= Int(scrollRow) + visible { scrollRow = CGFloat(next - visible + 1) }
        scrollRow = max(0, min(max(0, CGFloat(count - visible)), scrollRow))
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        if handleShadeDoubleClick(event) { return }
        let p = convert(event.locationInWindow, from: nil)

        if shaded {
            if Layout.shadeRestoreButton.contains(p) { onToggleShade?(); return }
            if Layout.shadeCloseButton.contains(p) { onClose?(); return }
            super.mouseDown(with: event)   // drag the window
            return
        }

        if closeButtonRect.contains(p) { onClose?(); return }

        if resizeGripRect.contains(p) {
            isResizing = true
            resizeStartFrame = window?.frame ?? .zero
            resizeStartMouseScreen = NSEvent.mouseLocation
            return
        }

        if maxScroll > 0, scrollTrackRect.contains(p) {
            let handle = scrollHandleRect
            // Clicking the trough jumps the handle to the pointer; clicking the
            // handle itself keeps the grab point so it doesn't lurch.
            scrollGrabOffset = handle.contains(p) ? p.y - handle.minY
                                                  : PlaylistGeometry.scrollHandleHeight / 2
            isDraggingScrollHandle = true
            updateScroll(to: p)
            return
        }

        if let hit = PlaylistButton.allCases.first(where: { buttonRect($0)?.contains(p) ?? false }) {
            switch hit {
            case .add, .rem, .sel, .misc, .list: popClusterMenu(hit)
            case .prev:  controller?.previous()
            case .play:  controller?.play()
            case .pause: controller?.togglePlayPause()
            case .stop:  controller?.stop()
            case .next:  controller?.next()
            case .eject: onEject?()
            }
            return
        }

        if let row = rowIndex(at: p) {
            window?.makeFirstResponder(self)   // so Delete-key removal targets the list
            if event.clickCount >= 2 {
                selection.selectSingle(row)
                onPlayIndex?(row)
            } else if event.modifierFlags.contains(.shift) {
                selection.selectRange(to: row)
            } else if event.modifierFlags.contains(.command) {
                selection.toggle(row)
            } else if selection.contains(row) {
                deferredSingleSelectRow = row   // keep the group draggable
            } else {
                selection.selectSingle(row)
            }
            if event.clickCount < 2 {
                armedDragRow = row
                dragStartPoint = p
                lastDragPoint = p
            }
            needsDisplay = true
            return
        }

        super.mouseDown(with: event)   // drag the window
    }

    override func mouseDragged(with event: NSEvent) {
        if isResizing {
            resizeWindow(with: event)
            return
        }
        if isDraggingScrollHandle {
            updateScroll(to: convert(event.locationInWindow, from: nil))
            return
        }
        if armedDragRow != nil || isReorderDragging {
            updateReorderDrag(with: event)
            return
        }
        super.mouseDragged(with: event)
    }

    private func updateScroll(to p: CGPoint) {
        scrollRow = PlaylistGeometry.scrollRow(forHandleTop: p.y - scrollGrabOffset,
                                               track: scrollTrackRect, maxScroll: maxScroll)
        needsDisplay = true
    }

    private func resizeWindow(with event: NSEvent) {
        guard let window else { return }
        let mouse = NSEvent.mouseLocation
        let dx = mouse.x - resizeStartMouseScreen.x
        let dy = mouse.y - resizeStartMouseScreen.y   // screen y grows upward
        let physical = PlaylistGeometry.snappedPhysicalSize(
            width: resizeStartFrame.width + dx,
            height: resizeStartFrame.height - dy, // drag down => taller
            scale: displayScale)
        let size = CGSize(width: physical.width / displayScale,
                          height: physical.height / displayScale)
        // Keep the top-left corner fixed.
        let top = resizeStartFrame.maxY
        window.setFrame(NSRect(x: resizeStartFrame.minX, y: top - physical.height,
                               width: physical.width, height: physical.height), display: true)
        setBoundsSize(size)
        needsDisplay = true
    }

    // MARK: Drag-to-reorder

    private func updateReorderDrag(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if !isReorderDragging {
            let moved = hypot(p.x - dragStartPoint.x, p.y - dragStartPoint.y)
            guard moved >= PlaylistView.reorderDragThreshold else { return }
            guard !selection.indices.isEmpty else { return }
            isReorderDragging = true
            deferredSingleSelectRow = nil       // the drag wins over the click
            startAutoScroll()
        }
        lastDragPoint = p
        updateDropIndex(at: p)
        needsDisplay = true
    }

    private func updateDropIndex(at p: CGPoint) {
        dropIndex = PlaylistGeometry.dropIndex(
            atY: p.y, bodyMinY: bodyRect.minY, rowHeight: rowHeight,
            scrollRow: scrollRow, count: controller?.playlist.count ?? 0)
    }

    /// The mouse-drag tracking loop runs the run loop in `.eventTracking`, so a
    /// plain `scheduledTimer` (default mode only) would never fire — add it to
    /// the common modes instead.
    private func startAutoScroll() {
        autoScrollTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            self?.autoScrollTick()
        }
        RunLoop.current.add(timer, forMode: .common)
        autoScrollTimer = timer
    }

    private func stopAutoScroll() {
        autoScrollTimer?.invalidate()
        autoScrollTimer = nil
    }

    private func autoScrollTick() {
        guard isReorderDragging, window != nil else { stopAutoScroll(); return }
        let step = PlaylistGeometry.autoScrollStep(
            atY: lastDragPoint.y, bodyMinY: bodyRect.minY, bodyMaxY: bodyRect.maxY,
            zone: rowHeight * 1.5)
        guard step != 0 else { return }
        let count = controller?.playlist.count ?? 0
        let maxScroll = max(0, CGFloat(count - visibleRowCount))
        let next = max(0, min(maxScroll, scrollRow + step))
        guard next != scrollRow else { return }
        scrollRow = next
        updateDropIndex(at: lastDragPoint)
        needsDisplay = true
    }

    private func finishReorderDrag() {
        stopAutoScroll()
        let moving = IndexSet(selection.indices)
        let destination = dropIndex ?? 0
        isReorderDragging = false
        dropIndex = nil
        armedDragRow = nil
        guard !moving.isEmpty else { needsDisplay = true; return }
        controller?.playlist.move(indices: moving, to: destination)
        selection.moved(moving, to: destination)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if isResizing {
            isResizing = false
            // Only persist when the drag actually changed the frame; a bare
            // grip click (no movement) shouldn't trigger a redundant write.
            if window?.frame != resizeStartFrame { onResizeEnd?() }
            return
        }
        if isReorderDragging {
            finishReorderDrag()
            return
        }
        if isDraggingScrollHandle {
            isDraggingScrollHandle = false
            needsDisplay = true
            return
        }
        if let row = deferredSingleSelectRow {
            selection.selectSingle(row)
            deferredSingleSelectRow = nil
            armedDragRow = nil
            needsDisplay = true
            return
        }
        armedDragRow = nil
        super.mouseUp(with: event)
    }

    /// Wheel scroll speed, tweakable from Settings > Playlist.
    var scrollSpeed: PlaylistScrollSpeed = PlaylistScrollStore.load()

    override func scrollWheel(with event: NSEvent) {
        let step = event.scrollingDeltaY / rowHeight * scrollSpeed.multiplier
        scrollRow = max(0, min(maxScroll, scrollRow - step))
        needsDisplay = true
    }

    // MARK: Cluster menus

    /// Classic tile metrics only apply when the skin actually ships the menu
    /// sprites; a partial `.wsz` without them falls back to the labelled coded
    /// panel, which needs the wider geometry.
    private func menuMetrics(for kind: PlaylistMenuKind) -> PlaylistMenuMetrics {
        skin?.image(.playlistMenuBar(kind)) != nil ? .classic : .coded
    }

    private func popClusterMenu(_ cluster: PlaylistButton) {
        guard let kind = PlaylistMenuKind(button: cluster) else { return }
        runSkinnedMenu(kind)
    }

    /// Runs the skinned popup with its own event-tracking loop, the way NSMenu
    /// would. Supports both classic interaction styles: click to open then click
    /// an item, or press-drag-release straight onto an item.
    private func runSkinnedMenu(_ kind: PlaylistMenuKind) {
        guard let window, let anchor = buttonRect(kind.button) else { return }
        let metrics = menuMetrics(for: kind)
        let items = kind.items
        let rect = PlaylistMenuGeometry.menuRect(anchor: anchor, itemCount: items.count,
                                                 metrics: metrics, bounds: bounds)
        openMenu = kind
        openMenuRect = rect
        hoveredMenuItem = nil
        pressedButton = kind.button

        let hadMouseMoved = window.acceptsMouseMovedEvents
        window.acceptsMouseMovedEvents = true
        defer {
            window.acceptsMouseMovedEvents = hadMouseMoved
            openMenu = nil
            openMenuRect = .zero
            hoveredMenuItem = nil
            pressedButton = nil
            needsDisplay = true
        }
        display()                                   // paint the open menu first

        var sawInitialMouseUp = false
        let mask: NSEvent.EventTypeMask = [.leftMouseUp, .leftMouseDown, .leftMouseDragged,
                                           .mouseMoved, .rightMouseDown, .keyDown]
        while let event = window.nextEvent(matching: mask) {
            if event.type == .keyDown {
                if event.keyCode == 53 { return }   // Esc closes
                continue
            }
            let p = convert(event.locationInWindow, from: nil)
            let hit = PlaylistMenuGeometry.itemIndex(at: p, menu: rect, metrics: metrics,
                                                     itemCount: items.count)
            switch event.type {
            case .mouseMoved, .leftMouseDragged:
                if hoveredMenuItem != hit {
                    hoveredMenuItem = hit
                    display()
                }
            case .leftMouseUp:
                // The bottom item sits on the button itself, so a plain click
                // (press and release without moving) must only open the menu.
                if !sawInitialMouseUp {
                    sawInitialMouseUp = true
                    if anchor.contains(p) { continue }
                }
                if let hit { perform(items[hit]); return }
                return
            case .leftMouseDown, .rightMouseDown:
                if let hit { perform(items[hit]) }
                return
            default:
                break
            }
        }
    }

    private func perform(_ action: PlaylistMenuAction) {
        let pl = controller?.playlist
        let count = pl?.count ?? 0
        switch action {
        case .addURL, .fileInfo, .miscOptions:
            break                                   // no GlowBobbin feature behind these yet
        case .addDir:          onAddDir?()
        case .addFile:         onAddFiles?()
        case .removeMisc:      pl?.removeMissingFiles(); selection.clear()
        case .removeAll:       pl?.clear(); selection.clear()
        case .crop:            crop()
        case .removeSelected:  removeSelected()
        case .invertSelection: selection.invert(count: count)
        case .selectZero:      selection.selectNone()
        case .selectAll:       selection.selectAll(count: count)
        case .sortList:        popSortMenu()
        case .newList:         pl?.clear(); selection.clear()
        case .saveList:        onSaveList?()
        case .loadList:        onLoadList?()
        }
        needsDisplay = true
    }

    /// SORT LIST has no sprite sub-menu in the classic skin, so it opens a
    /// native menu (this is what Winamp/Webamp do for the sort options too).
    private func popSortMenu() {
        guard let anchor = buttonRect(.misc) else { return }
        let count = controller?.playlist.count ?? 0
        let menu = NSMenu()
        func sortItem(_ title: String, _ kind: TrackSort) {
            menu.addItem(ClosureMenuItem(title: title, enabled: count > 0) { [weak self] in
                self?.controller?.playlist.sort(by: kind); self?.selection.clear()
            })
        }
        sortItem("by Title", .title); sortItem("by Filename", .filename); sortItem("by Path", .path)
        menu.addItem(ClosureMenuItem(title: "Reverse", enabled: count > 0) { [weak self] in
            self?.controller?.playlist.reverse(); self?.selection.clear() })
        menu.addItem(ClosureMenuItem(title: "Randomize", enabled: count > 0) { [weak self] in
            self?.controller?.playlist.randomizeOrder(); self?.selection.clear() })
        menu.popUp(positioning: nil, at: NSPoint(x: anchor.midX, y: anchor.minY), in: self)
    }

    private func removeSelected() {
        controller?.playlist.removeTracks(at: IndexSet(selection.indices))
        selection.clear()
        needsDisplay = true
    }

    private func crop() {
        controller?.playlist.crop(to: IndexSet(selection.indices))
        selection.clear()
        needsDisplay = true
    }

    // MARK: Drag & drop (skins handled by base; audio/playlist files here)

    override func handleFileDrop(_ urls: [URL]) -> Bool {
        onDropURLs?(urls)
        return true
    }
}
