import XCTest
import AppKit
@testable import GlowBobbin

/// A lightweight `DockWindow` double with a controllable frame and visibility.
final class FakeWindow: DockWindow {
    var frame: CGRect
    var isVisible: Bool

    init(x: CGFloat = 0, y: CGFloat = 0, width: CGFloat = 275, height: CGFloat, visible: Bool = true) {
        self.frame = CGRect(x: x, y: y, width: width, height: height)
        self.isVisible = visible
    }

    func setFrameOrigin(_ point: NSPoint) {
        frame.origin = point
    }
}

final class DockControllerTests: XCTestCase {
    private func makeStack(mainH: CGFloat = 116, eqH: CGFloat = 116, plH: CGFloat = 232,
                           eqVisible: Bool = true, plVisible: Bool = true)
        -> (DockController, FakeWindow, FakeWindow, FakeWindow) {
        let main = FakeWindow(x: 100, y: 500, height: mainH)
        let eq = FakeWindow(x: 40, y: 40, height: eqH, visible: eqVisible)
        let pl = FakeWindow(x: 70, y: 70, height: plH, visible: plVisible)
        let dock = DockController()
        dock.setWindows([main, eq, pl])
        return (dock, main, eq, pl)
    }

    func testStackAllPacksWindowsFlushBelowAnchor() {
        let (dock, main, eq, pl) = makeStack()
        dock.stackAll()
        XCTAssertEqual(eq.frame.minX, main.frame.minX)
        XCTAssertEqual(pl.frame.minX, main.frame.minX)
        XCTAssertEqual(eq.frame.maxY, main.frame.minY, accuracy: 0.001)
        XCTAssertEqual(pl.frame.maxY, eq.frame.minY, accuracy: 0.001)
    }

    func testStackAllSkipsHiddenWindow() {
        let (dock, main, _, pl) = makeStack(eqVisible: false)
        dock.stackAll()
        // Playlist docks directly under the main window; hidden EQ is skipped.
        XCTAssertEqual(pl.frame.minX, main.frame.minX)
        XCTAssertEqual(pl.frame.maxY, main.frame.minY, accuracy: 0.001)
    }

    func testDragNearDockedPositionSnaps() {
        let (dock, main, _, pl) = makeStack(eqVisible: false)
        let target = CGPoint(x: main.frame.minX + 5, y: main.frame.minY - pl.frame.height - 4)
        dock.window(pl, draggedTo: target)
        XCTAssertEqual(pl.frame.minX, main.frame.minX, accuracy: 0.001)
        XCTAssertEqual(pl.frame.maxY, main.frame.minY, accuracy: 0.001)
    }

    func testDragFarDoesNotSnap() {
        let (dock, _, _, pl) = makeStack(eqVisible: false)
        let target = CGPoint(x: 900, y: 900)
        dock.window(pl, draggedTo: target)
        XCTAssertEqual(pl.frame.origin, target)
    }

    func testDraggingAnchorMovesDockedWindows() {
        let (dock, main, eq, pl) = makeStack()
        dock.stackAll()
        let eqTopBefore = eq.frame.maxY
        let plTopBefore = pl.frame.maxY
        let delta = CGPoint(x: 30, y: -20)
        let newOrigin = CGPoint(x: main.frame.minX + delta.x, y: main.frame.minY + delta.y)
        dock.window(main, draggedTo: newOrigin)
        XCTAssertEqual(eq.frame.maxY, eqTopBefore + delta.y, accuracy: 0.001)
        XCTAssertEqual(pl.frame.maxY, plTopBefore + delta.y, accuracy: 0.001)
        XCTAssertEqual(eq.frame.minX, main.frame.minX)
    }

    func testUndockedWindowDoesNotFollowAnchor() {
        let (dock, main, eq, pl) = makeStack()
        dock.stackAll()
        dock.window(pl, draggedTo: CGPoint(x: 900, y: 100))   // undock playlist
        let plBefore = pl.frame.origin
        dock.window(main, draggedTo: CGPoint(x: main.frame.minX, y: main.frame.minY - 50))
        XCTAssertEqual(pl.frame.origin, plBefore)
        XCTAssertEqual(eq.frame.maxY, main.frame.minY, accuracy: 0.001)
    }

    func testDoubleSizeRestacksOnlyDockedWindowsAndScalesSnapDistance() {
        let (dock, main, eq, pl) = makeStack(mainH: 232, eqH: 232, plH: 464)
        dock.displayScale = 2
        dock.stackAll()
        dock.window(pl, draggedTo: CGPoint(x: 900, y: 100))
        let detached = pl.frame.origin
        main.frame.size.height = 28
        eq.frame.size.height = 28
        dock.restackDocked()
        XCTAssertEqual(eq.frame.maxY, main.frame.minY, accuracy: 0.001)
        XCTAssertEqual(pl.frame.origin, detached)

        let target = CGPoint(x: eq.frame.minX + 24,
                             y: eq.frame.minY - pl.frame.height - 24)
        dock.window(pl, draggedTo: target)
        XCTAssertEqual(pl.frame.maxY, eq.frame.minY, accuracy: 0.001)
    }
}

final class WindowGroupOrderTests: XCTestCase {
    // A minimal reference-type double; only identity + a visibility flag matter.
    final class W { let visible: Bool; init(_ v: Bool = true) { visible = v } }

    func testKeyCompanionRaisesWholeGroupWithKeyLast() {
        let main = W(), eq = W(), pl = W()
        let group = [main, eq, pl]
        // Clicking the playlist (a companion) must raise the WHOLE group,
        // including main, with the key window raised LAST (topmost).
        let seq = WindowGroupOrder.raiseSequence(group: group, visible: { $0.visible }, key: pl)
        XCTAssertEqual(seq.count, 3)
        XCTAssertTrue(seq.contains { $0 === main })   // main is raised (the bug: it wasn't)
        XCTAssertTrue(seq.last === pl)                // key window ends up on top
    }

    func testKeyMainRaisesCompanionsThenMainLast() {
        let main = W(), eq = W(), pl = W()
        let seq = WindowGroupOrder.raiseSequence(group: [main, eq, pl], visible: { $0.visible }, key: main)
        XCTAssertEqual(seq.count, 3)
        XCTAssertTrue(seq.last === main)
    }

    func testHiddenWindowsAreSkipped() {
        let main = W(), eq = W(false), pl = W()
        let seq = WindowGroupOrder.raiseSequence(group: [main, eq, pl], visible: { $0.visible }, key: pl)
        XCTAssertEqual(seq.count, 2)                  // eq hidden -> skipped
        XCTAssertFalse(seq.contains { $0 === eq })
        XCTAssertTrue(seq.last === pl)
    }
}
