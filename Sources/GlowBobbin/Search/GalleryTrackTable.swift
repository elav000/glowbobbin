import AppKit

/// An album's tracks presented with the same columns and cells as Songs.
/// The outer artist/album detail scroll view owns vertical scrolling.
final class GalleryTrackTable: NSView, NSTableViewDataSource, NSTableViewDelegate,
    NSMenuItemValidation {
    var onAdd: (([LibraryRow], Bool) -> Void)?
    var onPlayNext: (([LibraryRow]) -> Void)?
    var onQueue: (([LibraryRow]) -> Void)?
    var onAddToServerPlaylist: (([LibraryRow]) -> Void)?
    var onDownload: (([LibraryRow]) -> Void)?
    var onRemoveDownload: (([LibraryRow]) -> Void)?
    var downloadState: (([LibraryRow]) -> String)?
    var onRemove: (([LibraryRow]) -> Void)?
    var onSelection: (() -> Void)?
    var selectedRows: [LibraryRow] {
        table.selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0] : nil }
    }

    private var rows: [LibraryRow]
    private let remoteDetail: Bool
    private let sourceNames: [UUID: String]
    private let artwork: LibraryArtworkResolver
    private let table = NSTableView()
    private let scroll = GalleryTrackScrollView()

    init(rows: [LibraryRow], sourceNames: [UUID: String], artwork: LibraryArtworkResolver,
         addMenuTitle: String = "Add to Playlist", remoteDetail: Bool = false) {
        self.rows = rows
        self.remoteDetail = remoteDetail
        self.sourceNames = sourceNames
        self.artwork = artwork
        super.init(frame: .zero)

        LibraryTrackTable.configure(table, compact: true, remoteDetail: remoteDetail)
        table.style = .plain
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(playSelected)
        if remoteDetail {
            table.autosaveName = "GlowBobbinRemoteDetailColumns"
            table.autosaveTableColumns = true
            table.allowsColumnReordering = true
            table.allowsColumnResizing = true
            table.headerView?.menu = LibraryTrackTable.columnMenu(for: table)
        }
        table.setDraggingSourceOperationMask(.copy, forLocal: true)
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        let menu = NSMenu()
        menu.addItem(withTitle: "Play Now", action: #selector(playSelected), keyEquivalent: "")
        menu.addItem(withTitle: "Play Next", action: #selector(playNextSelected), keyEquivalent: "")
        menu.addItem(withTitle: "Add to Playlist", action: #selector(queueSelected), keyEquivalent: "")
        if remoteDetail {
            menu.addItem(.separator())
            menu.addItem(withTitle: "Add to Jellyfin Playlist…", action: #selector(addToServerPlaylist), keyEquivalent: "")
            menu.addItem(withTitle: addMenuTitle, action: #selector(addSelected), keyEquivalent: "")
        } else {
            menu.addItem(.separator())
            menu.addItem(withTitle: "Remove from Library", action: #selector(removeSelected), keyEquivalent: "")
            menu.addItem(withTitle: "Show in Finder", action: #selector(showInFinder), keyEquivalent: "")
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Download", action: #selector(downloadSelected), keyEquivalent: "")
        menu.addItem(withTitle: "Remove Download", action: #selector(removeDownloadSelected), keyEquivalent: "")
        menu.items.forEach { $0.target = self }
        table.menu = menu

        scroll.documentView = table
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = false
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        wantsLayer = true
        layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
        layer?.cornerRadius = 8
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.07
        layer?.shadowRadius = 5
        layer?.shadowOffset = CGSize(width: 0, height: -1)
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 8
        scroll.layer?.masksToBounds = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            // The table header lives in NSScrollView's separate header clip view,
            // and a horizontal scroller can consume space below the rows. The
            // old 28-point allowance clipped the final row on both detail views.
            heightAnchor.constraint(equalToConstant: CGFloat(rows.count) *
                (table.rowHeight + table.intercellSpacing.height) +
                (table.headerView?.frame.height ?? 28) + 24)
        ])
        table.reloadData()
        if let preview = ProcessInfo.processInfo.environment["GLOWBOBBIN_LIBRARY_TRACK_PREVIEW"],
           let row = Int(preview), rows.indices.contains(row) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
        guard remoteDetail, let descriptor = table.sortDescriptors.first,
              let key = descriptor.key else { return }
        let selectedPaths = Set(selectedRows.map(\.path))
        rows.sort { RemoteTrackSort.precedes($0, $1, columnID: key,
                                              ascending: descriptor.ascending) }
        table.reloadData()
        table.selectRowIndexes(IndexSet(rows.indices.filter { selectedPaths.contains(rows[$0].path) }),
                               byExtendingSelection: false)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        LibraryTrackTable.cell(for: rows[row], columnID: tableColumn?.identifier.rawValue ?? "",
                               in: tableView, owner: self, sourceNames: sourceNames,
                               artwork: artwork)
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        revealSelectedRow()
        onSelection?()
    }

    private func revealSelectedRow() {
        let row = table.selectedRow
        guard rows.indices.contains(row) else { return }
        // NSTableView scrolls its own clip view as the arrow keys move. This
        // table is fully expanded inside the artist/album detail scroller, so
        // that inner movement cannot reveal a row below the visible detail.
        var ancestor = superview
        while let view = ancestor {
            if let outer = view as? NSScrollView, let document = outer.documentView {
                let rowInDocument = table.convert(table.rect(ofRow: row), to: document)
                document.scrollToVisible(rowInDocument.insetBy(dx: 0, dy: -6))
                return
            }
            ancestor = view.superview
        }
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard rows.indices.contains(row) else { return nil }
        if rows[row].remoteReference != nil {
            return LibraryDraggedTrack(row: rows[row]).pasteboardItem()
        }
        return URL(fileURLWithPath: rows[row].path) as NSURL
    }

    private var actionRows: [LibraryRow] {
        let clicked = table.clickedRow
        if rows.indices.contains(clicked), !table.selectedRowIndexes.contains(clicked) {
            return [rows[clicked]]
        }
        return selectedRows
    }

    @objc private func playSelected() {
        let picked = actionRows
        if !picked.isEmpty { onAdd?(picked, true) }
    }

    @objc private func addSelected() {
        let picked = actionRows
        if !picked.isEmpty { onAdd?(picked, false) }
    }

    @objc private func playNextSelected() {
        let picked = actionRows
        if !picked.isEmpty { onPlayNext?(picked) }
    }

    @objc private func queueSelected() {
        let picked = actionRows
        guard !picked.isEmpty else { return }
        if let onQueue { onQueue(picked) }
        else { onAdd?(picked, false) }
    }

    @objc private func addToServerPlaylist() {
        let picked = actionRows
        if !picked.isEmpty { onAddToServerPlaylist?(picked) }
    }

    @objc private func showInFinder() {
        let urls = actionRows.filter { $0.remoteReference == nil }
            .map { URL(fileURLWithPath: $0.path) }
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    @objc private func downloadSelected() { onDownload?(actionRows) }
    @objc private func removeDownloadSelected() { onRemoveDownload?(actionRows) }

    @objc private func removeSelected() {
        onRemove?(actionRows.filter { $0.remoteReference != nil })
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let state = downloadState?(actionRows) ?? ""
        if menuItem.action == #selector(downloadSelected) {
            menuItem.title = state == "Downloaded" ? "Downloaded" : state == "Downloading…" ? state : "Download"
            return onDownload != nil && state == "Download"
        }
        if menuItem.action == #selector(removeDownloadSelected) {
            menuItem.title = state == "Downloading…" ? "Cancel Download" : "Remove Download"
            return onRemoveDownload != nil && (state == "Downloaded" || state == "Downloading…" ||
                actionRows.contains { $0.remoteReference.flatMap { JellyfinDownloads.shared.localURL(for: $0) } != nil })
        }
        if menuItem.action == #selector(removeSelected) {
            return onRemove != nil && actionRows.contains { $0.remoteReference != nil }
        }
        guard menuItem.action == #selector(showInFinder) else { return !actionRows.isEmpty }
        return actionRows.contains { $0.remoteReference == nil }
    }
}

/// The containing artist/album detail owns vertical scrolling. The inner
/// table still handles horizontal movement and row drags.
private final class GalleryTrackScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) {
            var ancestor = superview
            while let view = ancestor {
                if let outer = view as? NSScrollView {
                    outer.scrollWheel(with: event)
                    return
                }
                ancestor = view.superview
            }
        }
        super.scrollWheel(with: event)
    }
}
