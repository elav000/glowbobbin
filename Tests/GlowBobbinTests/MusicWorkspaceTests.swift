import AppKit
import XCTest
@testable import GlowBobbin

final class MusicWorkspaceTests: XCTestCase {
    func testSidebarFiltersRetainSelectionAndFollowSourceAndCategory() throws {
        let path = NSTemporaryDirectory() + "workspace-filter-\(UUID().uuidString).sqlite"
        defer {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
        }
        let db = try XCTUnwrap(LibraryDatabase(path: path))
        let local = LibraryBrowserWindowController(database: db, scanner: LibraryScanner(database: db),
            colors: .classic, onAdd: { _, _ in }, onPlayNext: { _ in }, onManageFolders: {})
        let remote = JellyfinRemoteBrowserWindowController(database: db, tokenLoader: { _, _ in nil },
            onConnect: {}, onAdded: { _ in }, onPlay: { _ in }, onPlayNext: { _ in }, onQueue: { _ in },
            onPlayItem: { _ in }, onSignOut: { _ in })
        let workspace = MusicWorkspaceWindowController { _ in }
        defer { workspace.window?.orderOut(nil) }
        workspace.install(local, at: .library)
        workspace.install(remote, at: .browse)
        workspace.show(.library)
        XCTAssertTrue(local.sidebarFilter.window === workspace.window)
        XCTAssertTrue(remote.sidebarFilter.superview === local.sidebarFilter.superview)
        XCTAssertFalse(local.sidebarFilter.isHidden)
        XCTAssertTrue(remote.sidebarFilter.isHidden)
        remote.sidebarFilter.addItem(withTitle: "Collection")
        remote.sidebarFilter.lastItem?.representedObject = "collection-id"
        remote.sidebarFilter.selectItem(at: remote.sidebarFilter.numberOfItems - 1)
        _ = remote.sidebarFilter.sendAction(remote.sidebarFilter.action, to: remote.sidebarFilter.target)
        workspace.show(.browse)
        XCTAssertTrue(local.sidebarFilter.isHidden)
        XCTAssertFalse(remote.sidebarFilter.isHidden)
        remote.selectNavigationCategory(1)
        XCTAssertFalse(remote.sidebarFilter.isHidden)
        XCTAssertEqual(remote.sidebarFilter.selectedItem?.representedObject as? String, "collection-id")
        remote.selectNavigationCategory(3)
        XCTAssertTrue(remote.sidebarFilter.isHidden)
        remote.selectNavigationCategory(2)
        XCTAssertFalse(remote.sidebarFilter.isHidden)
        XCTAssertEqual(remote.sidebarFilter.selectedItem?.representedObject as? String, "collection-id")
        workspace.show(.library)
        remote.selectNavigationCategory(0)
        XCTAssertTrue(remote.sidebarFilter.isHidden)
        XCTAssertFalse(local.sidebarFilter.isHidden)
    }

    func testSourceAndCategoryNavigationReflectDestination() throws {
        var requested: MusicWorkspaceWindowController.Destination?
        let workspace = MusicWorkspaceWindowController { requested = $0 }
        defer { workspace.window?.orderOut(nil) }
        func descendants(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap(descendants)
        }
        let controls = descendants(try XCTUnwrap(workspace.window?.contentView))
        let picker = try XCTUnwrap(controls.compactMap { $0 as? NSPopUpButton }.first)
        let playlists = try XCTUnwrap(controls.compactMap { $0 as? NSButton }.first { $0.title == "All Playlists" })
        let folders = try XCTUnwrap(controls.compactMap { $0 as? NSButton }.first { $0.title == "Folders" })
        workspace.show(.library)
        XCTAssertEqual(picker.titleOfSelectedItem, "My Library")
        XCTAssertFalse(playlists.isEnabled)
        XCTAssertTrue(folders.isHidden)
        XCTAssertEqual(picker.item(at: 1)?.isEnabled, picker.item(at: 1)?.representedObject != nil)
        XCTAssertTrue(picker.item(at: 1)?.title.contains("Disconnected") == true)
        picker.selectItem(at: 1)
        _ = picker.sendAction(picker.action, to: picker.target)
        XCTAssertEqual(requested, .browse)
        workspace.show(.browse)
        XCTAssertTrue(playlists.isEnabled)
        XCTAssertFalse(folders.isHidden)
        workspace.show(.settings)
        XCTAssertNotEqual(picker.indexOfSelectedItem, 0)
        workspace.show(.library)
        XCTAssertEqual(picker.indexOfSelectedItem, 0)
        XCTAssertFalse(playlists.isEnabled)
    }

    func testNavigationRetainsEmbeddedContentAndInvokesDestination() throws {
        var requested: MusicWorkspaceWindowController.Destination?
        let workspace = MusicWorkspaceWindowController { requested = $0 }
        defer { workspace.window?.orderOut(nil) }
        let library = NSWindowController(window: NSWindow(contentRect: NSRect(x: 0, y: 0, width: 850, height: 560),
            styleMask: [.titled], backing: .buffered, defer: false))
        let browse = NSWindowController(window: NSWindow(contentRect: NSRect(x: 0, y: 0, width: 850, height: 560),
            styleMask: [.titled], backing: .buffered, defer: false))
        let libraryView = try XCTUnwrap(library.window?.contentView)
        let browseView = try XCTUnwrap(browse.window?.contentView)
        let field = NSSearchField()
        field.stringValue = "Hook"
        libraryView.addSubview(field)
        workspace.install(library, at: .library)
        workspace.install(browse, at: .browse)
        workspace.show(.browse)
        XCTAssertTrue(libraryView.isHidden)
        XCTAssertFalse(browseView.isHidden)
        workspace.show(.library)
        XCTAssertFalse(libraryView.isHidden)
        XCTAssertTrue(browseView.isHidden)
        XCTAssertEqual(field.stringValue, "Hook")
        XCTAssertTrue(libraryView.window === workspace.window)
        XCTAssertNil(library.window?.contentView)
        func findButton(_ view: NSView) -> NSButton? {
            if let button = view as? NSButton, button.title == "Settings" { return button }
            return view.subviews.compactMap(findButton).first
        }
        try XCTUnwrap(findButton(try XCTUnwrap(workspace.window?.contentView))).performClick(nil)
        XCTAssertEqual(requested, .settings)
    }
}
