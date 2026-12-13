import AppKit

enum JellyfinPlaylistMove {
    static func destination(from source: Int, dropRow: Int, count: Int) -> Int? {
        guard count > 0, (0..<count).contains(source), (0...count).contains(dropRow) else {
            return nil
        }
        let destination = min(dropRow > source ? dropRow - 1 : dropRow, count - 1)
        return destination == source ? nil : destination
    }
}

private final class JellyfinPlaylistTrackTable: NSTableView {
    override func menu(for event: NSEvent) -> NSMenu? {
        let index = row(at: convert(event.locationInWindow, from: nil))
        guard index >= 0 else { return nil }
        if !selectedRowIndexes.contains(index) {
            selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        }
        return super.menu(for: event)
    }
}

/// Server playlist order lives here, separate from GlowBobbin's playback queue.
final class JellyfinPlaylistBrowserView: NSView, NSTableViewDataSource, NSTableViewDelegate,
    NSMenuItemValidation {
    struct Track {
        let entryID: String
        let row: LibraryRow
        let playable: Bool
    }

    var onSelectPlaylist: ((JellyfinClient.ServerPlaylist) -> Void)?
    var onPlay: (([LibraryRow]) -> Void)?
    var onQueue: (([LibraryRow]) -> Void)?
    var onMove: ((String, Int) -> Void)?
    var onRemove: (([String]) -> Void)?

    private let artwork = LibraryArtworkResolver()
    private let playlistTable = NSTableView()
    private let trackTable = JellyfinPlaylistTrackTable()
    private let title = NSTextField(labelWithString: "Choose a playlist")
    private let detail = NSTextField(labelWithString: "")
    private let moveUp = NSButton(title: "Move Up", target: nil, action: nil)
    private let moveDown = NSButton(title: "Move Down", target: nil, action: nil)
    private var sourceNames: [UUID: String] = [:]
    private var playlists: [JellyfinClient.ServerPlaylist] = []
    private var visiblePlaylists: [JellyfinClient.ServerPlaylist] = []
    private(set) var selectedPlaylistID: String?
    var selectedPlaylistName: String? {
        visiblePlaylists.first(where: { $0.id == selectedPlaylistID })?.name
    }
    private var tracks: [Track] = []
    private var busy = false
    private var connectionAvailable = false
    private static let dragType = NSPasteboard.PasteboardType("com.glowbobbin.jellyfin-playlist-entry")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        buildViews()
    }
    required init?(coder: NSCoder) { fatalError() }

    func restorePlaylist(_ id: String) {
        if let index = visiblePlaylists.firstIndex(where: { $0.id == id }) {
            playlistTable.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            selectPlaylist(visiblePlaylists[index])
        }
    }

    func setPlaylists(_ values: [JellyfinClient.ServerPlaylist], query: String = "") {
        playlists = values
        filter(query)
    }

    func filter(_ query: String) {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        visiblePlaylists = playlists.filter {
            term.isEmpty || $0.name.localizedStandardContains(term)
        }
        playlistTable.reloadData()
        let index = visiblePlaylists.firstIndex { $0.id == selectedPlaylistID } ??
            (visiblePlaylists.isEmpty ? nil : 0)
        if let index {
            playlistTable.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            selectPlaylist(visiblePlaylists[index])
        } else {
            selectedPlaylistID = nil
            tracks = []
            trackTable.reloadData()
            title.stringValue = term.isEmpty ? "Choose a playlist" : "No matching playlists"
            detail.stringValue = ""
            updateButtons()
        }
    }

    func setTracks(_ values: [Track], playlistName: String, source: JellyfinSource) {
        let previous = Set(selectedTracks.map(\.entryID))
        tracks = values
        sourceNames = [source.id: source.displayName]
        title.stringValue = playlistName
        detail.stringValue = "\(values.count) item\(values.count == 1 ? "" : "s") · Drag to reorder."
        trackTable.reloadData()
        let selected = IndexSet(values.indices.filter { previous.contains(values[$0].entryID) })
        trackTable.selectRowIndexes(selected, byExtendingSelection: false)
        if let first = selected.first { trackTable.scrollRowToVisible(first) }
        updateButtons()
    }

    func setBusy(_ value: Bool) {
        busy = value
        updateButtons()
    }

    func setConnectionAvailable(_ value: Bool) {
        connectionAvailable = value
        updateButtons()
    }

    private func selectPlaylist(_ playlist: JellyfinClient.ServerPlaylist) {
        guard selectedPlaylistID != playlist.id else { return }
        selectedPlaylistID = playlist.id
        tracks = []
        trackTable.reloadData()
        title.stringValue = playlist.name
        detail.stringValue = "Loading songs…"
        updateButtons()
        onSelectPlaylist?(playlist)
    }

    private var selectedTracks: [Track] {
        trackTable.selectedRowIndexes.compactMap { tracks.indices.contains($0) ? tracks[$0] : nil }
    }

    private var actionTracks: [Track] {
        let clicked = trackTable.clickedRow
        if tracks.indices.contains(clicked), !trackTable.selectedRowIndexes.contains(clicked) {
            return [tracks[clicked]]
        }
        return selectedTracks
    }

    private func updateButtons() {
        let selected = trackTable.selectedRow
        moveUp.isEnabled = connectionAvailable && !busy &&
            trackTable.numberOfSelectedRows == 1 && selected > 0
        moveDown.isEnabled = connectionAvailable && !busy && trackTable.numberOfSelectedRows == 1 &&
            selected >= 0 && selected < tracks.count - 1
    }

    private func buildViews() {
        let left = NSView()
        let right = NSView()
        let listScroll = NSScrollView()
        let trackScroll = NSScrollView()
        for card in [left, right] {
            card.wantsLayer = true
            card.layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
            card.layer?.cornerRadius = 9
            card.layer?.masksToBounds = true
            card.translatesAutoresizingMaskIntoConstraints = false
            addSubview(card)
        }

        let playlistColumn = NSTableColumn(identifier: .init("playlist"))
        playlistColumn.title = "Playlists"
        playlistColumn.width = 220
        playlistTable.addTableColumn(playlistColumn)
        playlistTable.headerView = nil
        playlistTable.rowHeight = 34
        playlistTable.dataSource = self
        playlistTable.delegate = self
        listScroll.documentView = playlistTable
        listScroll.hasVerticalScroller = true
        listScroll.drawsBackground = false
        listScroll.translatesAutoresizingMaskIntoConstraints = false
        left.addSubview(listScroll)

        LibraryTrackTable.configure(trackTable, remotePicker: true)
        for column in trackTable.tableColumns {
            switch column.identifier.rawValue {
            case "title": column.width = 145
            case "artist": column.width = 110
            case "duration": column.width = 55
            default: column.isHidden = true
            }
        }
        trackTable.dataSource = self
        trackTable.delegate = self
        trackTable.target = self
        trackTable.doubleAction = #selector(playSelected)
        trackTable.setDraggingSourceOperationMask(.move, forLocal: true)
        trackTable.registerForDraggedTypes([Self.dragType])
        let menu = NSMenu()
        menu.addItem(withTitle: "Play Now", action: #selector(playSelected), keyEquivalent: "")
        menu.addItem(withTitle: "Add to GlowBobbin Playlist", action: #selector(queueSelected), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Move Up", action: #selector(moveSelectedUp), keyEquivalent: "")
        menu.addItem(withTitle: "Move Down", action: #selector(moveSelectedDown), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Remove from Jellyfin Playlist", action: #selector(removeSelected), keyEquivalent: "")
        menu.items.forEach { $0.target = self }
        trackTable.menu = menu
        trackScroll.documentView = trackTable
        trackScroll.hasVerticalScroller = true
        trackScroll.hasHorizontalScroller = false
        trackScroll.autohidesScrollers = true
        trackScroll.drawsBackground = false
        trackScroll.translatesAutoresizingMaskIntoConstraints = false
        right.addSubview(trackScroll)

        title.font = .systemFont(ofSize: 20, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingTail
        moveUp.target = self
        moveUp.action = #selector(moveSelectedUp)
        moveDown.target = self
        moveDown.action = #selector(moveSelectedDown)
        for view in [title, detail, moveUp, moveDown] {
            view.translatesAutoresizingMaskIntoConstraints = false
            right.addSubview(view)
        }
        NSLayoutConstraint.activate([
            left.leadingAnchor.constraint(equalTo: leadingAnchor),
            left.topAnchor.constraint(equalTo: topAnchor),
            left.bottomAnchor.constraint(equalTo: bottomAnchor),
            left.widthAnchor.constraint(equalToConstant: 225),
            right.leadingAnchor.constraint(equalTo: left.trailingAnchor, constant: 12),
            right.trailingAnchor.constraint(equalTo: trailingAnchor),
            right.topAnchor.constraint(equalTo: topAnchor),
            right.bottomAnchor.constraint(equalTo: bottomAnchor),
            listScroll.leadingAnchor.constraint(equalTo: left.leadingAnchor),
            listScroll.trailingAnchor.constraint(equalTo: left.trailingAnchor),
            listScroll.topAnchor.constraint(equalTo: left.topAnchor),
            listScroll.bottomAnchor.constraint(equalTo: left.bottomAnchor),
            title.leadingAnchor.constraint(equalTo: right.leadingAnchor, constant: 14),
            title.trailingAnchor.constraint(equalTo: right.trailingAnchor, constant: -14),
            title.topAnchor.constraint(equalTo: right.topAnchor, constant: 12),
            detail.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            detail.trailingAnchor.constraint(equalTo: title.trailingAnchor),
            detail.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 3),
            moveDown.trailingAnchor.constraint(equalTo: right.trailingAnchor, constant: -14),
            moveDown.bottomAnchor.constraint(equalTo: right.bottomAnchor, constant: -12),
            moveUp.trailingAnchor.constraint(equalTo: moveDown.leadingAnchor, constant: -8),
            moveUp.centerYAnchor.constraint(equalTo: moveDown.centerYAnchor),
            trackScroll.leadingAnchor.constraint(equalTo: right.leadingAnchor),
            trackScroll.trailingAnchor.constraint(equalTo: right.trailingAnchor),
            trackScroll.topAnchor.constraint(equalTo: detail.bottomAnchor, constant: 12),
            trackScroll.bottomAnchor.constraint(equalTo: moveDown.topAnchor, constant: -10)
        ])
        updateButtons()
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        tableView === playlistTable ? visiblePlaylists.count : tracks.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if tableView === playlistTable {
            let id = NSUserInterfaceItemIdentifier("playlistName")
            let cell = tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView ?? NSTableCellView()
            cell.identifier = id
            if cell.textField == nil {
                let label = NSTextField(labelWithString: "")
                label.translatesAutoresizingMaskIntoConstraints = false
                label.lineBreakMode = .byTruncatingTail
                cell.addSubview(label)
                cell.textField = label
                NSLayoutConstraint.activate([
                    label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 12),
                    label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
                    label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
                ])
            }
            cell.textField?.stringValue = visiblePlaylists[row].name
            return cell
        }
        return LibraryTrackTable.cell(for: tracks[row].row,
            columnID: tableColumn?.identifier.rawValue ?? "", in: tableView, owner: self,
            sourceNames: sourceNames, artwork: artwork)
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let table = notification.object as? NSTableView else { return }
        if table === playlistTable, visiblePlaylists.indices.contains(table.selectedRow) {
            selectPlaylist(visiblePlaylists[table.selectedRow])
        } else if table === trackTable { updateButtons() }
    }

    @objc private func playSelected() {
        guard connectionAvailable else { return }
        let rows = actionTracks.filter(\.playable).map(\.row)
        if !rows.isEmpty { onPlay?(rows) }
    }
    @objc private func queueSelected() {
        guard connectionAvailable else { return }
        let rows = actionTracks.filter(\.playable).map(\.row)
        if !rows.isEmpty { onQueue?(rows) }
    }
    @objc private func moveSelectedUp() {
        let index = trackTable.selectedRow
        if connectionAvailable && !busy && trackTable.numberOfSelectedRows == 1 && index > 0 {
            onMove?(tracks[index].entryID, index - 1)
        }
    }
    @objc private func moveSelectedDown() {
        let index = trackTable.selectedRow
        if connectionAvailable && !busy && trackTable.numberOfSelectedRows == 1 && tracks.indices.contains(index),
           index < tracks.count - 1 {
            onMove?(tracks[index].entryID, index + 1)
        }
    }
    @objc private func removeSelected() {
        let ids = actionTracks.map(\.entryID)
        if connectionAvailable && !busy && !ids.isEmpty { onRemove?(ids) }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(moveSelectedUp): return connectionAvailable && !busy && actionTracks.count == 1 &&
            tracks.firstIndex { $0.entryID == actionTracks[0].entryID }.map { $0 > 0 } == true
        case #selector(moveSelectedDown): return connectionAvailable && !busy && actionTracks.count == 1 &&
            tracks.firstIndex { $0.entryID == actionTracks[0].entryID }.map { $0 < tracks.count - 1 } == true
        case #selector(removeSelected): return connectionAvailable && !busy && !actionTracks.isEmpty
        case #selector(playSelected), #selector(queueSelected):
            return connectionAvailable && actionTracks.contains(where: \.playable)
        default: return !actionTracks.isEmpty
        }
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard tableView === trackTable, tracks.indices.contains(row), !busy,
              connectionAvailable,
              tableView.numberOfSelectedRows <= 1 else { return nil }
        let item = NSPasteboardItem()
        item.setString(tracks[row].entryID, forType: Self.dragType)
        return item
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo,
                   proposedRow row: Int, proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        guard tableView === trackTable, connectionAvailable, !busy,
              info.draggingSource as? NSTableView === trackTable,
              let id = info.draggingPasteboard.string(forType: Self.dragType),
              tracks.contains(where: { $0.entryID == id }) else { return [] }
        tableView.setDropRow(row, dropOperation: .above)
        return .move
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo,
                   row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        guard let id = info.draggingPasteboard.string(forType: Self.dragType),
              let sourceIndex = tracks.firstIndex(where: { $0.entryID == id }) else { return false }
        guard let destination = JellyfinPlaylistMove.destination(
            from: sourceIndex, dropRow: row, count: tracks.count) else { return false }
        onMove?(id, destination)
        return true
    }
}
