import AppKit

/// Borderless window that can still become key/main so our custom views receive
/// keyboard and mouse events.
final class SkinWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    var displayScale: CGFloat

    init(size: CGSize, displayScale: CGFloat = 1) {
        self.displayScale = displayScale
        super.init(
            contentRect: NSRect(origin: .zero,
                                size: CGSize(width: size.width * displayScale,
                                             height: size.height * displayScale)),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = false
    }

    /// Keep a fixed logical coordinate system while changing the physical
    /// window size. AppKit scales drawing and inverse-scales hit testing.
    func setLogicalSize(_ logicalSize: CGSize) {
        var next = frame
        let top = next.maxY
        next.size = CGSize(width: logicalSize.width * displayScale,
                           height: logicalSize.height * displayScale)
        next.origin.y = top - next.height
        setFrame(next, display: true)
        contentView?.setBoundsSize(logicalSize)
        contentView?.needsDisplay = true
        invalidateShadow()
    }
}

/// Base view for skinned windows. Handles window dragging through a
/// `DockController`; subclasses opt out for regions that are interactive
/// controls by returning `false` from `isDraggable(at:)`.
class SkinDragView: NSView {
    weak var dock: DockController?

    /// Non-rectangular clip for the window's silhouette (base 275×116, flipped
    /// top-left coords), or nil for a full rectangle. Set by AppDelegate from
    /// the current skin's `regionPolygons`.
    var regionClipPath: CGPath?

    /// Intersect the current drawing clip with the region path (non-zero fill).
    /// Call FIRST inside `draw(_:)` of shaped views. No-op when unshaped.
    func clipToRegion() {
        guard let path = regionClipPath,
              let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.addPath(path)
        ctx.clip()   // intersects with the existing (dirtyRect) clip; non-zero
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let path = regionClipPath else { return super.hitTest(point) }
        // hitTest's point is in the superview's coordinate system; convert to
        // this (flipped) view's local coords before the geometric test.
        let local = convert(point, from: superview)
        return path.contains(local, using: .winding) ? super.hitTest(point) : nil
    }

    /// Called when a `.wsz` skin file is dropped on this window.
    var onSkinDropped: ((URL) -> Void)?
    var onLibraryTracksDropped: (([LibraryDraggedTrack]) -> Void)?
    /// Called when the title bar is double-clicked to toggle window shade.
    var onToggleShade: (() -> Void)?

    override var isFlipped: Bool { true }   // top-left origin to match Layout

    /// Deliver the first click to an inactive window as a normal event so a
    /// click-drag works immediately instead of only focusing the window.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Region (view coords) where a double-click toggles window shade.
    func shadeToggleRegion() -> CGRect { .zero }

    /// Returns true if this mouse-down was a shade-toggling double-click.
    func handleShadeDoubleClick(_ event: NSEvent) -> Bool {
        guard event.clickCount == 2 else { return false }
        let point = convert(event.locationInWindow, from: nil)
        guard shadeToggleRegion().contains(point) else { return false }
        onToggleShade?()
        return true
    }

    private var dragOffset: CGPoint = .zero
    private var isDraggingWindow = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL, LibraryDraggedTrack.pasteboardType])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL, LibraryDraggedTrack.pasteboardType])
    }

    // MARK: Cursor hosting

    /// Set by AppDelegate so this view can report itself to the controller.
    weak var cursorController: CursorController?
    var cursorWindowKind: WindowKind = .main
    /// Subclasses override to report their shade state.
    var isShadedForCursor: Bool { false }

    private var cursorTracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = cursorTracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds,
                               options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        cursorTracking = t
    }

    override func mouseEntered(with event: NSEvent) { cursorController?.enter(self) }
    override func mouseExited(with event: NSEvent) { cursorController?.exit(self) }

    /// Return false where a mouse-down should be treated as a control
    /// interaction rather than the start of a window drag. Point is in this
    /// view's (flipped, top-left) coordinate space.
    func isDraggable(at point: CGPoint) -> Bool { true }

    /// Handle dropped non-skin files (e.g. audio into the playlist). Return
    /// true if consumed. Default: ignore.
    func handleFileDrop(_ urls: [URL]) -> Bool { false }

    override func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        guard isDraggable(at: local), let window else {
            super.mouseDown(with: event)
            return
        }
        let mouse = NSEvent.mouseLocation
        dragOffset = CGPoint(x: mouse.x - window.frame.minX, y: mouse.y - window.frame.minY)
        isDraggingWindow = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDraggingWindow, let window else {
            super.mouseDragged(with: event)
            return
        }
        let mouse = NSEvent.mouseLocation
        let proposed = CGPoint(x: mouse.x - dragOffset.x, y: mouse.y - dragOffset.y)
        if let dock {
            dock.window(window, draggedTo: proposed)
        } else {
            window.setFrameOrigin(proposed)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if isDraggingWindow {
            isDraggingWindow = false
        } else {
            super.mouseUp(with: event)
        }
    }

    // MARK: Drag & drop (skins on any window, files via override)

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if onLibraryTracksDropped != nil,
           sender.draggingPasteboard.types?.contains(LibraryDraggedTrack.pasteboardType) == true {
            return .copy
        }
        return sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: nil)
            ? NSDragOperation.copy : NSDragOperation()
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let libraryTracks = LibraryDraggedTrack.read(from: sender.draggingPasteboard)
        if !libraryTracks.isEmpty, let onLibraryTracksDropped {
            onLibraryTracksDropped(libraryTracks)
            return true
        }
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL],
              !urls.isEmpty else { return false }
        if let skin = urls.first(where: { $0.pathExtension.lowercased() == "wsz" }) {
            onSkinDropped?(skin)
            return true
        }
        return handleFileDrop(urls)
    }
}

extension SkinDragView: CursorHost {
    var kind: WindowKind { cursorWindowKind }
    var contentSize: CGSize { bounds.size }
    var isShaded: Bool { isShadedForCursor }
    func pointInContent() -> CGPoint? {
        guard let window, window.isVisible else { return nil }
        let local = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        guard bounds.contains(local) else { return nil }
        if let path = regionClipPath, !path.contains(local, using: .winding) { return nil }
        return local
    }
    func isFrontmostUnderPointer() -> Bool {
        guard NSApp.isActive, let window, window.isVisible else { return false }
        let top = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
        return top == window.windowNumber
    }
}
