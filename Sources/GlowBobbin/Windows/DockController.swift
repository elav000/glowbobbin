import AppKit

/// The window behavior the dock needs. `NSWindow` satisfies it directly; tests
/// inject lightweight doubles.
protocol DockWindow: AnyObject {
    var frame: CGRect { get }
    func setFrameOrigin(_ point: NSPoint)
    var isVisible: Bool { get }
}

extension NSWindow: DockWindow {}

/// Coordinates a vertical stack of borderless windows so they behave like
/// Winamp's docked main / equalizer / playlist trio. Hidden windows are
/// skipped, so the visible windows always stack directly beneath one another.
/// Each window (below the anchor) can be docked to the visible window above it;
/// dragging a window moves every docked window beneath it as a group, and
/// dragging near its docked position snaps it back.
final class DockController {
    /// Windows in stack order, top to bottom. Index 0 is the anchor (main).
    private var order: [DockWindow] = []
    /// Windows currently docked to the visible window above them.
    private var dockedWindows: Set<ObjectIdentifier> = []

    private let snapDistance: CGFloat = 15
    var displayScale: CGFloat = 1

    func setWindows(_ windows: [DockWindow]) {
        order = windows
        dockedWindows = Set(windows.map { ObjectIdentifier($0) })
    }

    private func isDocked(_ window: DockWindow) -> Bool {
        dockedWindows.contains(ObjectIdentifier(window))
    }

    private func setDocked(_ window: DockWindow, _ docked: Bool) {
        if docked { dockedWindows.insert(ObjectIdentifier(window)) }
        else { dockedWindows.remove(ObjectIdentifier(window)) }
    }

    private func visibleWindows() -> [DockWindow] {
        order.filter { $0.isVisible }
    }

    /// Snap the visible windows into a docked stack beneath the anchor.
    func stackAll() {
        let visible = visibleWindows()
        guard visible.count > 1 else { return }
        for i in 1..<visible.count {
            setDocked(visible[i], true)
            visible[i].setFrameOrigin(dockedOrigin(above: visible[i - 1], window: visible[i]))
        }
    }

    /// Reposition only windows that were already docked. Scaling should not
    /// pull a deliberately detached companion back into the stack.
    func restackDocked() {
        let visible = visibleWindows()
        guard visible.count > 1 else { return }
        for i in 1..<visible.count where isDocked(visible[i]) {
            visible[i].setFrameOrigin(dockedOrigin(above: visible[i - 1], window: visible[i]))
        }
    }

    /// Called by a window's drag view with the proposed new bottom-left origin.
    func window(_ window: DockWindow, draggedTo proposedOrigin: CGPoint) {
        let visible = visibleWindows()
        guard let vIdx = visible.firstIndex(where: { $0 === window }) else {
            window.setFrameOrigin(proposedOrigin)
            return
        }
        if vIdx == 0 {
            moveGroup(anchorIndex: 0, in: visible, to: proposedOrigin)
        } else {
            snapAndMove(vIdx, in: visible, to: proposedOrigin)
        }
    }

    // MARK: - Movement

    /// Move the anchor and all consecutively-docked windows below it.
    private func moveGroup(anchorIndex index: Int, in visible: [DockWindow], to origin: CGPoint) {
        let anchor = visible[index]
        let delta = CGPoint(x: origin.x - anchor.frame.minX, y: origin.y - anchor.frame.minY)
        anchor.setFrameOrigin(origin)
        dragDockedBelow(index, in: visible, delta: delta)
    }

    /// Move a lower window, snapping to the visible window above it, and drag
    /// along any docked windows beneath it.
    private func snapAndMove(_ index: Int, in visible: [DockWindow], to proposedOrigin: CGPoint) {
        let window = visible[index]
        let above = visible[index - 1]
        var origin = proposedOrigin

        let target = dockedOrigin(above: above, window: window)
        let threshold = snapDistance * displayScale
        if abs(origin.x - target.x) < threshold && abs(origin.y - target.y) < threshold {
            origin = target
            setDocked(window, true)
        } else {
            setDocked(window, false)
        }

        let delta = CGPoint(x: origin.x - window.frame.minX, y: origin.y - window.frame.minY)
        window.setFrameOrigin(origin)
        dragDockedBelow(index, in: visible, delta: delta)
    }

    /// Shift every consecutively-docked window below `index` by `delta`.
    private func dragDockedBelow(_ index: Int, in visible: [DockWindow], delta: CGPoint) {
        var i = index + 1
        while i < visible.count && isDocked(visible[i]) {
            let win = visible[i]
            win.setFrameOrigin(CGPoint(x: win.frame.minX + delta.x, y: win.frame.minY + delta.y))
            i += 1
        }
    }

    /// Bottom-left origin that places `window` flush beneath `above`, left edges
    /// aligned.
    private func dockedOrigin(above: DockWindow, window: DockWindow) -> CGPoint {
        CGPoint(x: above.frame.minX, y: above.frame.minY - window.frame.height)
    }
}
