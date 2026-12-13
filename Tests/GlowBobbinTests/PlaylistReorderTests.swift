import XCTest
@testable import GlowBobbin

/// Drag-to-reorder: the pure model + geometry behind dragging selected playlist
/// rows to a new position (issue: playlist drag-reorder parity).
final class PlaylistMoveTests: XCTestCase {
    private func track(_ name: String) -> Track {
        Track(url: URL(fileURLWithPath: "/m/\(name).mp3"), title: name)
    }

    private func names(_ pl: Playlist) -> [String] {
        pl.tracks.map { $0.url!.deletingPathExtension().lastPathComponent }
    }

    func testMoveSingleRowDown() {
        let pl = Playlist()
        pl.replace(with: [track("a"), track("b"), track("c"), track("d")])
        pl.move(indices: IndexSet([0]), to: 3)          // drop before "d"
        XCTAssertEqual(names(pl), ["b", "c", "a", "d"])
    }

    func testMoveSingleRowUp() {
        let pl = Playlist()
        pl.replace(with: [track("a"), track("b"), track("c"), track("d")])
        pl.move(indices: IndexSet([2]), to: 1)          // drop between a and b
        XCTAssertEqual(names(pl), ["a", "c", "b", "d"])
    }

    func testMoveToEndUsesCountAsDestination() {
        let pl = Playlist()
        pl.replace(with: [track("a"), track("b"), track("c")])
        pl.move(indices: IndexSet([0]), to: 3)          // past the last row
        XCTAssertEqual(names(pl), ["b", "c", "a"])
    }

    func testMoveNonContiguousSelectionCollapsesIntoBlock() {
        let pl = Playlist()
        pl.replace(with: [track("a"), track("b"), track("c"), track("d"), track("e")])
        pl.move(indices: IndexSet([0, 2]), to: 4)       // a + c land before "e"
        XCTAssertEqual(names(pl), ["b", "d", "a", "c", "e"])
    }

    func testMovePreservesRelativeOrderOfMovedRows() {
        let pl = Playlist()
        pl.replace(with: [track("a"), track("b"), track("c"), track("d")])
        pl.move(indices: IndexSet([1, 3]), to: 0)       // b then d, to the top
        XCTAssertEqual(names(pl), ["b", "d", "a", "c"])
    }

    func testMoveKeepsPlayingTrackByIdentity() {
        let pl = Playlist()
        let a = track("a"), b = track("b"), c = track("c")
        pl.replace(with: [a, b, c])
        pl.setCurrent(2)                                 // playing "c"
        pl.move(indices: IndexSet([2]), to: 0)
        XCTAssertTrue(pl.currentTrack === c)             // same instance still playing
        XCTAssertEqual(pl.currentIndex, 0)               // index followed the move
    }

    func testMoveKeepsPlayingTrackWhenOtherRowsMoveAroundIt() {
        let pl = Playlist()
        let a = track("a"), b = track("b"), c = track("c")
        pl.replace(with: [a, b, c])
        pl.setCurrent(1)                                 // playing "b"
        pl.move(indices: IndexSet([0]), to: 3)           // a -> end
        XCTAssertTrue(pl.currentTrack === b)
        XCTAssertEqual(pl.currentIndex, 0)               // b shifted up
    }

    func testMoveHandlesDuplicateURLsByInstance() {
        let pl = Playlist()
        let dupe = URL(fileURLWithPath: "/m/same.mp3")
        let first = Track(url: dupe), second = Track(url: dupe), other = track("z")
        pl.replace(with: [first, second, other])
        pl.setCurrent(1)                                 // the SECOND duplicate
        pl.move(indices: IndexSet([0]), to: 3)           // first dupe -> end
        XCTAssertTrue(pl.currentTrack === second)
        XCTAssertEqual(pl.currentIndex, 0)
    }

    func testMoveNotifiesOnChange() {
        let pl = Playlist()
        pl.replace(with: [track("a"), track("b")])
        var fired = 0
        pl.onChange = { fired += 1 }
        pl.move(indices: IndexSet([0]), to: 2)
        XCTAssertEqual(fired, 1)
    }

    func testMoveIsNoOpForEmptyOrUnchangedDestination() {
        let pl = Playlist()
        pl.replace(with: [track("a"), track("b"), track("c")])
        var fired = 0
        pl.onChange = { fired += 1 }
        pl.move(indices: IndexSet(), to: 1)              // nothing selected
        pl.move(indices: IndexSet([1]), to: 1)           // dropped on itself
        pl.move(indices: IndexSet([1]), to: 2)           // just past itself
        XCTAssertEqual(names(pl), ["a", "b", "c"])
        XCTAssertEqual(fired, 0)                         // no redraw churn
    }

    func testMoveIgnoresOutOfRangeIndicesAndClampsDestination() {
        let pl = Playlist()
        pl.replace(with: [track("a"), track("b")])
        pl.move(indices: IndexSet([0, 9]), to: 99)
        XCTAssertEqual(names(pl), ["b", "a"])
    }
}

final class PlaylistSelectionMoveTests: XCTestCase {
    func testSelectionFollowsRowsMovedDown() {
        var s = PlaylistSelection()
        s.selectSingle(0)
        s.moved(IndexSet([0]), to: 3)                    // a -> index 2 of 4
        XCTAssertEqual(s.indices, [2])
        XCTAssertEqual(s.anchor, 2)
    }

    func testSelectionFollowsRowsMovedUp() {
        var s = PlaylistSelection()
        s.selectSingle(2)
        s.moved(IndexSet([2]), to: 1)
        XCTAssertEqual(s.indices, [1])
        XCTAssertEqual(s.anchor, 1)
    }

    func testSelectionBecomesContiguousBlockAfterMultiRowMove() {
        var s = PlaylistSelection()
        s.selectSingle(0); s.toggle(2)                   // {0,2}
        s.moved(IndexSet([0, 2]), to: 4)                 // block starts at 4-2 = 2
        XCTAssertEqual(s.indices, [2, 3])
        XCTAssertEqual(s.anchor, 2)
    }

    func testSelectionBlockAtTop() {
        var s = PlaylistSelection()
        s.selectSingle(1); s.toggle(3)
        s.moved(IndexSet([1, 3]), to: 0)
        XCTAssertEqual(s.indices, [0, 1])
        XCTAssertEqual(s.anchor, 0)
    }

    func testMovedIsNoOpForEmptySet() {
        var s = PlaylistSelection()
        s.selectSingle(1)
        s.moved(IndexSet(), to: 0)
        XCTAssertEqual(s.indices, [1])
    }
}

final class PlaylistDragGeometryTests: XCTestCase {
    private let rowHeight: CGFloat = 12
    private let bodyMinY: CGFloat = 20

    private func dropIndex(_ y: CGFloat, scrollRow: CGFloat = 0, count: Int = 5) -> Int {
        PlaylistGeometry.dropIndex(atY: y, bodyMinY: bodyMinY, rowHeight: rowHeight,
                                   scrollRow: scrollRow, count: count)
    }

    func testDropIndexSnapsToNearestRowBoundary() {
        XCTAssertEqual(dropIndex(bodyMinY + 1), 0)          // top of row 0 -> before it
        XCTAssertEqual(dropIndex(bodyMinY + 11), 1)         // bottom of row 0 -> after it
        XCTAssertEqual(dropIndex(bodyMinY + 13), 1)         // top of row 1 -> before it
        XCTAssertEqual(dropIndex(bodyMinY + 18), 2)         // past row 1's midpoint
    }

    func testDropIndexAccountsForScrollOffset() {
        XCTAssertEqual(dropIndex(bodyMinY + 1, scrollRow: 3), 3)
        XCTAssertEqual(dropIndex(bodyMinY + 11, scrollRow: 3), 4)
    }

    func testDropIndexClampsToListBounds() {
        XCTAssertEqual(dropIndex(bodyMinY - 500), 0)
        XCTAssertEqual(dropIndex(bodyMinY + 500), 5)        // == count (append at end)
        XCTAssertEqual(dropIndex(bodyMinY + 500, count: 0), 0)
    }

    private func autoScroll(_ y: CGFloat) -> CGFloat {
        PlaylistGeometry.autoScrollStep(atY: y, bodyMinY: 20, bodyMaxY: 140, zone: 12)
    }

    func testAutoScrollIsZeroInTheMiddle() {
        XCTAssertEqual(autoScroll(80), 0)
    }

    func testAutoScrollGoesUpNearTopEdge() {
        XCTAssertLessThan(autoScroll(22), 0)
        XCTAssertLessThan(autoScroll(-40), autoScroll(22))   // further out scrolls faster
    }

    func testAutoScrollGoesDownNearBottomEdge() {
        XCTAssertGreaterThan(autoScroll(138), 0)
        XCTAssertGreaterThan(autoScroll(300), autoScroll(138))
    }

    func testAutoScrollIsClampedToAMaxStep() {
        XCTAssertLessThanOrEqual(autoScroll(9999), 3)
        XCTAssertGreaterThanOrEqual(autoScroll(-9999), -3)
    }
}

/// Drives the real `PlaylistView` mouse handlers with synthetic events (no
/// window, no run loop) to cover the drag state machine: arming, the movement
/// threshold, and the deferred click-selection that keeps a group draggable.
final class PlaylistViewDragTests: XCTestCase {
    private func makeView(trackCount: Int) -> (PlaylistView, PlayerController) {
        let controller = PlayerController()
        controller.add((0..<trackCount).map {
            Track(url: URL(fileURLWithPath: "/m/\($0).mp3"), title: "t\($0)")
        }, play: false)
        let view = PlaylistView(frame: NSRect(x: 0, y: 0, width: 275, height: 232))
        view.controller = controller
        return (view, controller)
    }

    /// Center of `row` in flipped view coordinates (scroll parked at the top).
    private func rowCenter(_ row: Int) -> CGPoint {
        CGPoint(x: 100,
                y: Layout.playlistTitleHeight + (CGFloat(row) + 0.5) * Layout.playlistRowHeight)
    }

    private func send(_ type: NSEvent.EventType, at viewPoint: CGPoint, to view: PlaylistView,
                      flags: NSEvent.ModifierFlags = [], clickCount: Int = 1) {
        let base = view.convert(viewPoint, to: nil)
        let event = NSEvent.mouseEvent(with: type, location: base, modifierFlags: flags,
                                       timestamp: 0, windowNumber: 0, context: nil,
                                       eventNumber: 0, clickCount: clickCount, pressure: 1)!
        switch type {
        case .leftMouseDown:    view.mouseDown(with: event)
        case .leftMouseDragged: view.mouseDragged(with: event)
        default:                view.mouseUp(with: event)
        }
    }

    private func titles(_ c: PlayerController) -> [String] {
        c.playlist.tracks.map { $0.url!.deletingPathExtension().lastPathComponent }
    }

    func testTinyMovementIsAClickNotAReorder() {
        let (view, c) = makeView(trackCount: 4)
        var p = rowCenter(0)
        send(.leftMouseDown, at: p, to: view)
        p.y += 2                                     // under the 3px threshold
        send(.leftMouseDragged, at: p, to: view)
        send(.leftMouseUp, at: p, to: view)
        XCTAssertEqual(titles(c), ["0", "1", "2", "3"])
        XCTAssertEqual(view.selectedRows, [0])
    }

    func testDragPastThresholdReordersTheRow() {
        let (view, c) = makeView(trackCount: 4)
        send(.leftMouseDown, at: rowCenter(0), to: view)
        send(.leftMouseDragged, at: rowCenter(2), to: view)
        send(.leftMouseUp, at: rowCenter(2), to: view)
        // Dropped on row 2's midpoint => insertion point 3, landing before "3".
        XCTAssertEqual(titles(c), ["1", "2", "0", "3"])
        XCTAssertEqual(view.selectedRows, [2])       // selection followed the row
    }

    func testDragMovesTheWholeMultiRowSelection() {
        let (view, c) = makeView(trackCount: 5)
        send(.leftMouseDown, at: rowCenter(0), to: view)
        send(.leftMouseUp, at: rowCenter(0), to: view)
        send(.leftMouseDown, at: rowCenter(1), to: view, flags: .command)
        send(.leftMouseUp, at: rowCenter(1), to: view, flags: .command)
        XCTAssertEqual(view.selectedRows, [0, 1])

        // Press on an already-selected row must NOT collapse the selection.
        send(.leftMouseDown, at: rowCenter(1), to: view)
        send(.leftMouseDragged, at: rowCenter(3), to: view)
        send(.leftMouseUp, at: rowCenter(3), to: view)
        XCTAssertEqual(titles(c), ["2", "3", "0", "1", "4"])
        XCTAssertEqual(view.selectedRows, [2, 3])
    }

    func testPlainClickOnSelectedRowCollapsesSelectionOnMouseUp() {
        let (view, c) = makeView(trackCount: 4)
        send(.leftMouseDown, at: rowCenter(0), to: view)
        send(.leftMouseUp, at: rowCenter(0), to: view)
        send(.leftMouseDown, at: rowCenter(1), to: view, flags: .command)
        send(.leftMouseUp, at: rowCenter(1), to: view, flags: .command)
        XCTAssertEqual(view.selectedRows, [0, 1])

        send(.leftMouseDown, at: rowCenter(0), to: view)     // no drag follows
        send(.leftMouseUp, at: rowCenter(0), to: view)
        XCTAssertEqual(view.selectedRows, [0])               // collapsed on mouse-up
        XCTAssertEqual(titles(c), ["0", "1", "2", "3"])      // and nothing moved
    }

    func testDragEndingOnItselfLeavesOrderUnchanged() {
        let (view, c) = makeView(trackCount: 4)
        send(.leftMouseDown, at: rowCenter(1), to: view)
        var p = rowCenter(1); p.x += 40                      // clears the threshold
        send(.leftMouseDragged, at: p, to: view)
        send(.leftMouseUp, at: p, to: view)
        XCTAssertEqual(titles(c), ["0", "1", "2", "3"])
    }

    func testDragBelowTheLastRowMovesToTheEnd() {
        let (view, c) = makeView(trackCount: 4)
        send(.leftMouseDown, at: rowCenter(0), to: view)
        let bottom = CGPoint(x: 100, y: 200)                 // empty space under the rows
        send(.leftMouseDragged, at: bottom, to: view)
        send(.leftMouseUp, at: bottom, to: view)
        XCTAssertEqual(titles(c), ["1", "2", "3", "0"])
        XCTAssertEqual(view.selectedRows, [3])
    }
}
