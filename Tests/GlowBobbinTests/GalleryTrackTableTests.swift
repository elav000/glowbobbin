import AppKit
import XCTest
@testable import GlowBobbin

final class GalleryTrackTableTests: XCTestCase {
    private final class FlippedDocument: NSView {
        override var isFlipped: Bool { true }
    }

    private func firstTrackTable(in view: NSView) -> GalleryTrackTable? {
        if let table = view as? GalleryTrackTable { return table }
        return view.subviews.compactMap(firstTrackTable(in:)).first
    }

    private func row(_ path: String, remote: TrackReference? = nil) -> LibraryRow {
        LibraryRow(path: path, root: "/music", filename: "song.mp3", artist: "Artist",
                   albumArtist: "Artist", album: "Album", title: "Song", trackNo: 1,
                   discNo: 1, year: nil, genre: nil, duration: 120, size: 1,
                   mtime: 1, tagsRead: 1, remoteReference: remote)
    }

    func testShowInFinderIsAvailableOnlyForLocalTrackSelection() throws {
        let remote = TrackReference.jellyfin(sourceID: UUID(), itemID: "abc123")
        let view = GalleryTrackTable(rows: [row("/music/song.mp3"),
                                           row("jellyfin://abc123", remote: remote)],
                                     sourceNames: [:], artwork: LibraryArtworkResolver())
        let scroll = try XCTUnwrap(view.subviews.first as? NSScrollView)
        let table = try XCTUnwrap(scroll.documentView as? NSTableView)
        let finder = try XCTUnwrap(table.menu?.item(withTitle: "Show in Finder"))

        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        XCTAssertTrue(view.validateMenuItem(finder))
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        XCTAssertFalse(view.validateMenuItem(finder))
    }

    func testRemoteDetailUsesLibraryImportActionAndCompactColumns() throws {
        let remote = TrackReference.jellyfin(sourceID: UUID(), itemID: "abc123")
        let view = GalleryTrackTable(rows: [row("jellyfin://abc123", remote: remote)],
                                     sourceNames: [:], artwork: LibraryArtworkResolver(),
                                     addMenuTitle: "Add to GlowBobbin Library", remoteDetail: true)
        let scroll = try XCTUnwrap(view.subviews.first as? NSScrollView)
        let table = try XCTUnwrap(scroll.documentView as? NSTableView)
        XCTAssertNotNil(table.menu?.item(withTitle: "Add to GlowBobbin Library"))
        XCTAssertNotNil(table.menu?.item(withTitle: "Play Next"))
        XCTAssertNotNil(table.menu?.item(withTitle: "Add to Playlist"))
        XCTAssertNil(table.menu?.item(withTitle: "Show in Finder"))
        XCTAssertNil(table.tableColumn(withIdentifier: .init("source")))
        XCTAssertNil(table.tableColumn(withIdentifier: .init("bpm")))
        XCTAssertTrue(try XCTUnwrap(table.tableColumn(withIdentifier: .init("bitrate"))).isHidden)
        XCTAssertFalse(try XCTUnwrap(table.tableColumn(withIdentifier: .init("title"))).isHidden)
    }

    func testRemoteDetailPlayNextUsesWholeMultiSelectionWithoutImporting() throws {
        let sourceID = UUID()
        let rows = (0..<3).map { index in
            row("glowbobbin-jellyfin://\(sourceID.uuidString)/item\(index)",
                remote: .jellyfin(sourceID: sourceID, itemID: "item\(index)"))
        }
        let view = GalleryTrackTable(rows: rows, sourceNames: [:],
                                     artwork: LibraryArtworkResolver(), remoteDetail: true)
        let scroll = try XCTUnwrap(view.subviews.first as? NSScrollView)
        let table = try XCTUnwrap(scroll.documentView as? NSTableView)
        XCTAssertTrue(table.allowsMultipleSelection)
        var queued: [LibraryRow] = []
        var imported = false
        view.onPlayNext = { queued = $0 }
        view.onAdd = { _, _ in imported = true }
        table.selectRowIndexes(IndexSet(integersIn: 0..<2), byExtendingSelection: false)
        let next = try XCTUnwrap(table.menu?.item(withTitle: "Play Next"))
        XCTAssertTrue(NSApplication.shared.sendAction(try XCTUnwrap(next.action),
                                                    to: next.target, from: next))
        XCTAssertEqual(queued.map(\.path), rows.prefix(2).map(\.path))
        XCTAssertFalse(imported)
        XCTAssertNotNil(view.tableView(table, pasteboardWriterForRow: 0))
    }

    func testLocalArtistDetailStillAddsSelectedTrackToPlaylist() throws {
        let gallery = LibraryGalleryView(frame: NSRect(x: 0, y: 0, width: 900, height: 650))
        var queued: [LibraryRow] = []
        gallery.onAdd = { rows, play in
            XCTAssertFalse(play)
            queued = rows
        }
        gallery.reload(rows: [row("/music/song.mp3")], query: "", mode: .artists)
        let detail = try XCTUnwrap(firstTrackTable(in: gallery))
        let scroll = try XCTUnwrap(detail.subviews.first as? NSScrollView)
        let table = try XCTUnwrap(scroll.documentView as? NSTableView)
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        let add = try XCTUnwrap(table.menu?.item(withTitle: "Add to Playlist"))
        XCTAssertTrue(NSApplication.shared.sendAction(try XCTUnwrap(add.action),
                                                    to: add.target, from: add))
        XCTAssertEqual(queued.map(\.path), ["/music/song.mp3"])
    }

    func testKeyboardSelectionRevealsRowInOuterDetailScroller() throws {
        let outer = NSScrollView(frame: NSRect(x: 0, y: 0, width: 380, height: 180))
        let document = FlippedDocument(frame: NSRect(x: 0, y: 0, width: 360, height: 1300))
        outer.documentView = document
        let rows = (0..<28).map { row("/music/song\($0).mp3") }
        let detail = GalleryTrackTable(rows: rows, sourceNames: [:],
                                       artwork: LibraryArtworkResolver())
        detail.frame = NSRect(x: 0, y: 120, width: 340, height: detail.fittingSize.height)
        document.addSubview(detail)
        document.layoutSubtreeIfNeeded()
        detail.layoutSubtreeIfNeeded()
        let inner = try XCTUnwrap(detail.subviews.first as? NSScrollView)
        let table = try XCTUnwrap(inner.documentView as? NSTableView)

        outer.contentView.scroll(to: .zero)
        table.selectRowIndexes(IndexSet(integer: 25), byExtendingSelection: false)
        XCTAssertGreaterThan(outer.contentView.bounds.origin.y, 700)
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        XCTAssertLessThan(outer.contentView.bounds.origin.y, 200)
    }
}
