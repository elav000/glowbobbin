import AppKit

private final class GalleryContextTableView: NSTableView {
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0 else { return nil }
        if !selectedRowIndexes.contains(row) {
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        return super.menu(for: event)
    }
}

private final class GalleryContextCollectionView: NSCollectionView {
    var onContextIndex: ((Int) -> Void)?
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let index = indexPathForItem(at: convert(event.locationInWindow, from: nil)) else { return nil }
        onContextIndex?(index.item)
        return super.menu(for: event)
    }
}

enum LibraryViewMode: Int {
    case songs, artists, albums
}

/// Artists split view and Albums cover grid. Both are projections
/// of the same LibraryRows used by Songs, including source-aware queue refs.
final class LibraryGalleryView: NSView, NSTableViewDataSource, NSTableViewDelegate,
    NSCollectionViewDataSource, NSCollectionViewDelegate {
    var onAdd: (([LibraryRow], Bool) -> Void)?
    var onPlayNext: (([LibraryRow]) -> Void)?
    var onQueue: (([LibraryRow]) -> Void)?
    var onAddToServerPlaylist: (([LibraryRow]) -> Void)?
    var onDownload: (([LibraryRow]) -> Void)?
    var onRemoveDownload: (([LibraryRow]) -> Void)?
    var downloadState: (([LibraryRow]) -> String)?
    var isInLibrary: (([LibraryRow]) -> Bool)?
    var onRemove: (([LibraryRow]) -> Void)?
    var isShowingAlbumDetail: Bool { mode == .albums && selectedAlbum != nil }
    var onSelection: (() -> Void)?
    var remoteImportMode = false { didSet { updateServerMenus() } }
    private let artwork = LibraryArtworkResolver()
    private var artists: [LibraryArtistGroup] = []
    private var albums: [LibraryAlbumGroup] = []
    private var mode: LibraryViewMode = .artists
    private var selectedAlbum: LibraryAlbumGroup?
    private var contextAlbumIndex: Int?
    private var sourceNames: [UUID: String] = [:]
    private weak var selectedTrackTable: GalleryTrackTable?

    var shortcutArtist: String? {
        mode == .artists && artists.indices.contains(artistList.selectedRow) ? artists[artistList.selectedRow].name : nil
    }
    var shortcutAlbum: String? { selectedAlbum?.title }
    var shortcutAlbumArtist: String? { selectedAlbum?.artist }

    var displayedCount: Int { mode == .artists ? artists.count : albums.count }

    private let artistPane = NSView()
    private let artistListCard = NSView()
    private let artistDetailCard = NSView()
    private let artistList = GalleryContextTableView()
    private let artistListScroll = NSScrollView()
    private let artistDetailScroll = NSScrollView()
    private let albumGridCard = NSView()
    private let albumDetailCard = NSView()
    private let albumGrid = GalleryContextCollectionView()
    private let albumGridScroll = NSScrollView()
    private let albumDetailScroll = NSScrollView()

    var selectedRows: [LibraryRow] {
        if let tracks = selectedTrackTable?.selectedRows, !tracks.isEmpty { return tracks }
        switch mode {
        case .songs: return []
        case .artists:
            guard artists.indices.contains(artistList.selectedRow) else { return [] }
            return artists[artistList.selectedRow].tracks
        case .albums:
            if let selectedAlbum { return selectedAlbum.tracks }
            guard let index = albumGrid.selectionIndexPaths.first?.item,
                  albums.indices.contains(index) else { return [] }
            return albums[index].tracks
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        buildViews()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func updateServerMenus() {
        guard remoteImportMode else {
            artistList.menu = nil
            albumGrid.menu = nil
            return
        }
        let artistMenu = NSMenu()
        artistMenu.addItem(withTitle: "Add Artist to Jellyfin Playlist…",
                           action: #selector(addArtistToServerPlaylist), keyEquivalent: "").target = self
        artistList.menu = artistMenu
        let albumMenu = NSMenu()
        albumMenu.addItem(withTitle: "Add Album to Jellyfin Playlist…",
                          action: #selector(addAlbumToServerPlaylist), keyEquivalent: "").target = self
        albumGrid.menu = albumMenu
        albumGrid.onContextIndex = { [weak self] in self?.contextAlbumIndex = $0 }
    }

    @objc private func addArtistToServerPlaylist() {
        guard artists.indices.contains(artistList.selectedRow) else { return }
        onAddToServerPlaylist?(artists[artistList.selectedRow].tracks)
    }

    @objc private func addAlbumToServerPlaylist() {
        guard let index = contextAlbumIndex,
              albums.indices.contains(index) else { return }
        onAddToServerPlaylist?(albums[index].tracks)
    }

    func reload(rows: [LibraryRow], query: String, mode: LibraryViewMode) {
        reload(snapshot: LibraryGallerySnapshot(rows: rows, query: query), mode: mode)
    }

    func reload(snapshot: LibraryGallerySnapshot, mode: LibraryViewMode) {
        self.mode = mode
        sourceNames = Dictionary(uniqueKeysWithValues: JellyfinSourceStore.all().map {
            ($0.id, $0.displayName)
        })
        selectedTrackTable = nil
        contextAlbumIndex = nil
        albums = snapshot.albums
        artists = snapshot.artists
        let previousArtist = artistList.selectedRow >= 0 && artistList.selectedRow < artistList.numberOfRows
            ? artistList.view(atColumn: 0, row: artistList.selectedRow, makeIfNecessary: false)
                .flatMap { ($0 as? LibraryArtistCell)?.representedName }
            : nil
        artistList.reloadData()
        albumGrid.reloadData()
        if mode == .artists {
            let row = artists.firstIndex { $0.name == previousArtist } ?? (artists.isEmpty ? -1 : 0)
            if row >= 0 { artistList.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
            rebuildArtistDetail()
        } else {
            selectedAlbum = nil
        }
        updateModeVisibility()
    }

    private func buildViews() {
        for view in [artistPane, albumGridCard, albumDetailCard] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: leadingAnchor),
                view.trailingAnchor.constraint(equalTo: trailingAnchor),
                view.topAnchor.constraint(equalTo: topAnchor),
                view.bottomAnchor.constraint(equalTo: bottomAnchor)
            ])
        }

        artistList.addTableColumn(NSTableColumn(identifier: .init("artist")))
        artistList.headerView = nil
        artistList.rowHeight = 54
        artistList.selectionHighlightStyle = .regular
        artistList.delegate = self
        artistList.dataSource = self
        artistListScroll.documentView = artistList
        artistListScroll.hasVerticalScroller = true
        artistDetailScroll.hasVerticalScroller = true
        artistDetailScroll.drawsBackground = false
        installScrollCard(artistListCard, scroll: artistListScroll)
        installScrollCard(artistDetailCard, scroll: artistDetailScroll)
        artistPane.addSubview(artistListCard)
        artistPane.addSubview(artistDetailCard)
        NSLayoutConstraint.activate([
            artistListCard.leadingAnchor.constraint(equalTo: artistPane.leadingAnchor),
            artistListCard.topAnchor.constraint(equalTo: artistPane.topAnchor),
            artistListCard.bottomAnchor.constraint(equalTo: artistPane.bottomAnchor),
            artistListCard.widthAnchor.constraint(equalToConstant: 220),
            artistDetailCard.leadingAnchor.constraint(equalTo: artistListCard.trailingAnchor, constant: 12),
            artistDetailCard.trailingAnchor.constraint(equalTo: artistPane.trailingAnchor),
            artistDetailCard.topAnchor.constraint(equalTo: artistPane.topAnchor),
            artistDetailCard.bottomAnchor.constraint(equalTo: artistPane.bottomAnchor)
        ])

        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = NSSize(width: 170, height: 222)
        layout.minimumInteritemSpacing = 16
        layout.minimumLineSpacing = 22
        layout.sectionInset = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        albumGrid.collectionViewLayout = layout
        albumGrid.dataSource = self
        albumGrid.delegate = self
        albumGrid.isSelectable = true
        albumGrid.allowsMultipleSelection = false
        albumGrid.register(LibraryAlbumCard.self,
                           forItemWithIdentifier: LibraryAlbumCard.reuseID)
        albumGridScroll.documentView = albumGrid
        albumGridScroll.hasVerticalScroller = true
        albumGridScroll.drawsBackground = false
        albumDetailScroll.hasVerticalScroller = true
        albumDetailScroll.drawsBackground = false
        installScrollCard(albumGridCard, scroll: albumGridScroll)
        installScrollCard(albumDetailCard, scroll: albumDetailScroll)
        updateModeVisibility()
    }

    private func installScrollCard(_ card: NSView, scroll: NSScrollView) {
        card.translatesAutoresizingMaskIntoConstraints = false
        card.wantsLayer = true
        card.layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
        card.layer?.cornerRadius = 10
        card.layer?.shadowColor = NSColor.black.cgColor
        card.layer?.shadowOpacity = 0.10
        card.layer?.shadowRadius = 8
        card.layer?.shadowOffset = CGSize(width: 0, height: -2)
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 10
        scroll.layer?.masksToBounds = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: card.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: card.bottomAnchor)
        ])
    }

    private func updateModeVisibility() {
        artistPane.isHidden = mode != .artists
        albumGridCard.isHidden = mode != .albums || selectedAlbum != nil
        albumDetailCard.isHidden = mode != .albums || selectedAlbum == nil
    }

    func numberOfRows(in tableView: NSTableView) -> Int { artists.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let artist = artists[row]
        let cell = tableView.makeView(withIdentifier: LibraryArtistCell.reuseID, owner: self)
            as? LibraryArtistCell ?? LibraryArtistCell()
        cell.identifier = LibraryArtistCell.reuseID
        cell.representedName = artist.name
        let artworkKey = artist.artworkRow.map { LibraryArtworkResolver.cacheKey(for: $0, maxPixel: 128) } ?? ""
        cell.representedArtworkKey = artworkKey
        cell.nameLabel.stringValue = artist.name
        let cachedImage = artist.artworkRow.flatMap { artwork.cachedThumbnail(for: $0, maxPixel: 128) }
        cell.imageView.imageScaling = cachedImage == nil ? .scaleProportionallyDown : .scaleProportionallyUpOrDown
        cell.imageView.image = cachedImage ?? LibraryArtworkPlaceholder.artist
        if let artRow = artist.artworkRow {
            let art = artwork
            let box = GalleryWeakBox(cell)
            Task.detached(priority: .utility) {
                guard let image = await art.thumbnail(for: artRow, maxPixel: 128) else { return }
                await MainActor.run {
                    guard let cell = box.value, cell.representedName == artist.name, cell.representedArtworkKey == artworkKey else { return }
                    cell.imageView.imageScaling = .scaleProportionallyUpOrDown
                    cell.imageView.image = image
                }
            }
        }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        rebuildArtistDetail()
        onSelection?()
    }

    func numberOfSections(in collectionView: NSCollectionView) -> Int { 1 }
    func collectionView(_ collectionView: NSCollectionView,
                        numberOfItemsInSection section: Int) -> Int { albums.count }

    func collectionView(_ collectionView: NSCollectionView,
                        itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: LibraryAlbumCard.reuseID,
                                           for: indexPath) as! LibraryAlbumCard
        let album = albums[indexPath.item]
        item.configure(album: album, artwork: artwork)
        return item
    }

    func collectionView(_ collectionView: NSCollectionView,
                        didSelectItemsAt indexPaths: Set<IndexPath>) {
        guard let index = indexPaths.first?.item, albums.indices.contains(index) else { return }
        selectedAlbum = albums[index]
        rebuildAlbumDetail()
        updateModeVisibility()
        onSelection?()
    }

    private func rebuildArtistDetail() {
        selectedTrackTable = nil
        guard artists.indices.contains(artistList.selectedRow) else {
            artistDetailScroll.documentView = emptyDocument("Select an artist")
            return
        }
        let artist = artists[artistList.selectedRow]
        let stack = documentStack()
        stack.addArrangedSubview(label(artist.name, size: 28, weight: .bold))
        stack.addArrangedSubview(label("\(artist.albums.count) albums · \(artist.tracks.count) songs",
                                       size: 12, color: .secondaryLabelColor))
        stack.addArrangedSubview(actions(for: artist.tracks))
        for album in artist.albums {
            let section = albumSection(album)
            stack.addArrangedSubview(section)
            section.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true
        }
        install(stack, in: artistDetailScroll)
    }

    private func rebuildAlbumDetail() {
        selectedTrackTable = nil
        guard let album = selectedAlbum else { return }
        let stack = documentStack()
        let back = GalleryButton(title: "‹  All Albums") { [weak self] in
            self?.selectedAlbum = nil
            self?.updateModeVisibility()
            self?.onSelection?()
        }
        back.bezelStyle = .inline
        stack.addArrangedSubview(back)
        let section = albumSection(album, large: true)
        stack.addArrangedSubview(section)
        section.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true
        install(stack, in: albumDetailScroll)
    }

    private func albumSection(_ album: LibraryAlbumGroup, large: Bool = false) -> NSView {
        let section = NSStackView()
        section.orientation = .vertical
        section.alignment = .leading
        section.spacing = 8
        section.edgeInsets = NSEdgeInsets(top: large ? 10 : 24, left: 0, bottom: 12, right: 0)

        let header = NSStackView()
        header.orientation = .horizontal
        header.alignment = .top
        header.spacing = 16
        let artSize: CGFloat = large ? 180 : 112
        let artView = SquareArtworkView(cornerRadius: 7, alignTop: true)
        let cachedImage = album.artworkRow.flatMap { artwork.cachedThumbnail(for: $0, maxPixel: 400) }
        artView.imageScaling = cachedImage == nil ? .scaleProportionallyDown : .scaleProportionallyUpOrDown
        artView.image = cachedImage ?? LibraryArtworkPlaceholder.album
        artView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            artView.widthAnchor.constraint(equalToConstant: artSize),
            artView.heightAnchor.constraint(equalToConstant: artSize)
        ])
        header.addArrangedSubview(artView)
        if let row = album.artworkRow {
            let art = artwork
            let box = GalleryWeakBox(artView)
            Task.detached(priority: .utility) {
                guard let image = await art.thumbnail(for: row, maxPixel: 400) else { return }
                await MainActor.run {
                    box.value?.imageScaling = .scaleProportionallyUpOrDown
                    box.value?.image = image
                }
            }
        }

        let info = NSStackView()
        info.orientation = .vertical
        info.alignment = .leading
        info.spacing = 5
        info.addArrangedSubview(label(album.title, size: large ? 23 : 18, weight: .semibold))
        info.addArrangedSubview(label("\(album.artist)  ·  \(album.year.map(String.init) ?? "—")  ·  \(album.tracks.count) songs",
                                      size: 11, color: .secondaryLabelColor))
        info.addArrangedSubview(actions(for: album.tracks))
        for disc in album.discs {
            if album.discs.count > 1 {
                info.addArrangedSubview(label("Disc \(disc.number)", size: 14, weight: .semibold))
            }
            let tracks = GalleryTrackTable(rows: disc.tracks, sourceNames: sourceNames,
                artwork: artwork,
                addMenuTitle: remoteImportMode ? "Add to GlowBobbin Library" : "Add to Playlist",
                remoteDetail: remoteImportMode)
            tracks.onAdd = { [weak self] rows, play in self?.onAdd?(rows, play) }
            tracks.onDownload = { [weak self] rows in self?.onDownload?(rows) }
            tracks.onRemoveDownload = { [weak self] rows in self?.onRemoveDownload?(rows) }
            tracks.downloadState = { [weak self] rows in self?.downloadState?(rows) ?? "" }
            tracks.onRemove = { [weak self] rows in self?.onRemove?(rows) }
            tracks.onPlayNext = { [weak self] rows in self?.onPlayNext?(rows) }
            tracks.onQueue = { [weak self] rows in
                guard let self else { return }
                if let onQueue = self.onQueue { onQueue(rows) }
                else { self.onAdd?(rows, false) }
            }
            tracks.onAddToServerPlaylist = { [weak self] rows in self?.onAddToServerPlaylist?(rows) }
            tracks.onSelection = { [weak self, weak tracks] in
                self?.selectedTrackTable = tracks
                self?.onSelection?()
            }
            info.addArrangedSubview(tracks)
            tracks.widthAnchor.constraint(equalTo: info.widthAnchor).isActive = true
        }
        header.addArrangedSubview(info)
        section.addArrangedSubview(header)
        header.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
        info.widthAnchor.constraint(equalTo: section.widthAnchor,
                                    constant: -(artSize + header.spacing)).isActive = true
        return section
    }

    func refreshActions() {
        let scroll = mode == .albums ? albumDetailScroll : artistDetailScroll
        let origin = scroll.documentVisibleRect.origin
        if mode == .albums, selectedAlbum != nil { rebuildAlbumDetail() }
        else if mode == .artists { rebuildArtistDetail() }
        scroll.layoutSubtreeIfNeeded()
        scroll.contentView.scroll(to: origin)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func actions(for rows: [LibraryRow]) -> NSView {
        let bar = NSStackView()
        bar.orientation = .horizontal
        bar.spacing = 8
        let play = GalleryButton(title: "▶ Play") { [weak self] in self?.onAdd?(rows, true) }
        play.bezelStyle = .rounded
        let saved = remoteImportMode && isInLibrary?(rows) == true
        let add = GalleryButton(title: remoteImportMode ? (saved ? "✓ In Library" : "+ Add to Library") : "+ Add to Playlist") {
            [weak self] in self?.onAdd?(rows, false)
        }
        add.isEnabled = !saved
        add.bezelStyle = .rounded
        bar.addArrangedSubview(play)
        bar.addArrangedSubview(add)
        let download = downloadState?(rows) ?? ""
        if !download.isEmpty {
            let button = GalleryButton(title: download == "Downloaded" ? "✓ Downloaded" : download) {
                [weak self] in self?.onDownload?(rows)
            }
            button.bezelStyle = .rounded
            button.isEnabled = download == "Download"
            bar.addArrangedSubview(button)
        }
        let more = NSPopUpButton(frame: .zero, pullsDown: true)
        more.title = "•••"
        more.bezelStyle = .rounded
        (more.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        more.setAccessibilityLabel("More album actions")
        let menu = NSMenu()
        menu.addItem(withTitle: "•••", action: nil, keyEquivalent: "")
        func item(_ title: String, action: @escaping () -> Void) {
            let target = GalleryMenuTarget(action)
            let item = NSMenuItem(title: title, action: #selector(GalleryMenuTarget.invoke), keyEquivalent: "")
            item.target = target
            item.representedObject = target
            menu.addItem(item)
        }
        item("Add to Queue") { [weak self] in
            guard let self else { return }
            if let onQueue = self.onQueue { onQueue(rows) } else { self.onAdd?(rows, false) }
        }
        if remoteImportMode {
            item("Add to Jellyfin Playlist…") { [weak self] in self?.onAddToServerPlaylist?(rows) }
        }
        if (!remoteImportMode || saved), rows.contains(where: { $0.remoteReference != nil }) {
            menu.addItem(.separator())
            item("Remove from Library") { [weak self] in self?.onRemove?(rows) }
        }
        if download == "Downloaded" || download == "Downloading…" || rows.contains(where: {
            $0.remoteReference.flatMap { JellyfinDownloads.shared.localURL(for: $0) } != nil
        }) {
            item(download == "Downloading…" ? "Cancel Download" : "Remove Download") {
                [weak self] in self?.onRemoveDownload?(rows)
            }
        }
        more.menu = menu
        bar.addArrangedSubview(more)
        return bar
    }

    private func documentStack() -> NSStackView {
        let stack = GalleryDocumentStack()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        return stack
    }

    private func install(_ stack: NSStackView, in scroll: NSScrollView) {
        scroll.documentView = stack
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        if let value = ProcessInfo.processInfo.environment["GLOWBOBBIN_LIBRARY_DETAIL_SCROLL"],
           let offset = Double(value) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                scroll.contentView.scroll(to: NSPoint(x: 0, y: offset))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
    }

    private func emptyDocument(_ message: String) -> NSView {
        let text = label(message, size: 14, color: .secondaryLabelColor)
        text.frame = NSRect(x: 20, y: 20, width: 240, height: 24)
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 80))
        view.addSubview(text)
        return view
    }

    private func label(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular,
                       color: NSColor = .labelColor) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = color
        label.lineBreakMode = .byTruncatingTail
        return label
    }

    func selectArtist(named name: String) {
        guard let index = artists.firstIndex(where: { $0.name == name })
            ?? artists.firstIndex(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { return }
        artistList.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        artistList.scrollRowToVisible(index)
        rebuildArtistDetail()
    }

    func selectAlbum(named name: String, artist: String? = nil) {
        guard let album = albums.first(where: { $0.title == name && (artist == nil || $0.artist == artist) })
            ?? albums.first(where: { $0.title.localizedCaseInsensitiveCompare(name) == .orderedSame && (artist == nil || $0.artist == artist) })
            else { return }
        selectedAlbum = album
        rebuildAlbumDetail()
        updateModeVisibility()
    }
}

private final class GalleryDocumentStack: NSStackView {
    override var isFlipped: Bool { true }
}

private final class GalleryWeakBox<T: AnyObject>: @unchecked Sendable {
    weak var value: T?
    init(_ value: T?) { self.value = value }
}

private final class GalleryButton: NSButton {
    private let click: () -> Void
    init(title: String, click: @escaping () -> Void) {
        self.click = click
        super.init(frame: .zero)
        self.title = title
        target = self
        action = #selector(tapped)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func tapped() { click() }
}

private final class LibraryArtistCell: NSView {
    static let reuseID = NSUserInterfaceItemIdentifier("LibraryArtistCell")
    var representedName = ""
    var representedArtworkKey = ""
    let imageView = SquareArtworkView(cornerRadius: 18)
    let nameLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        imageView.imageScaling = .scaleProportionallyDown
        imageView.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = .systemFont(ofSize: 12, weight: .medium)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)
        addSubview(nameLabel)
        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 36),
            imageView.heightAnchor.constraint(equalToConstant: 36),
            nameLabel.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 9),
            nameLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}

private final class LibraryAlbumCard: NSCollectionViewItem {
    static let reuseID = NSUserInterfaceItemIdentifier("LibraryAlbumCard")
    private let cover = SquareArtworkView(cornerRadius: 7, alignTop: true)
    private let titleLabel = NSTextField(labelWithString: "")
    private let artistLabel = NSTextField(labelWithString: "")
    private var representedKey = ""

    override func loadView() {
        let root = NSView()
        cover.imageScaling = .scaleProportionallyDown
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.alignment = .center
        artistLabel.alignment = .center
        artistLabel.font = .systemFont(ofSize: 11)
        artistLabel.textColor = .secondaryLabelColor
        artistLabel.lineBreakMode = .byTruncatingTail
        for child in [cover, titleLabel, artistLabel] {
            child.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(child)
        }
        NSLayoutConstraint.activate([
            cover.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            cover.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            cover.topAnchor.constraint(equalTo: root.topAnchor),
            cover.heightAnchor.constraint(equalTo: cover.widthAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            titleLabel.topAnchor.constraint(equalTo: cover.bottomAnchor, constant: 10),
            artistLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            artistLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            artistLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2)
        ])
        view = root
    }

    func configure(album: LibraryAlbumGroup, artwork: LibraryArtworkResolver) {
        let key = album.artworkRow.map { LibraryArtworkResolver.cacheKey(for: $0, maxPixel: 400) }
            ?? "\(album.artist)|\(album.title)"
        representedKey = key
        titleLabel.stringValue = album.title
        artistLabel.stringValue = album.artist
        let cachedImage = album.artworkRow.flatMap { artwork.cachedThumbnail(for: $0, maxPixel: 400) }
        cover.imageScaling = cachedImage == nil ? .scaleProportionallyDown : .scaleProportionallyUpOrDown
        cover.image = cachedImage ?? LibraryArtworkPlaceholder.album
        guard let row = album.artworkRow else { return }
        let box = GalleryWeakBox(self)
        Task.detached(priority: .utility) {
            guard let image = await artwork.thumbnail(for: row, maxPixel: 400) else { return }
            await MainActor.run {
                guard let item = box.value, item.representedKey == key else { return }
                item.cover.imageScaling = .scaleProportionallyUpOrDown
                item.cover.image = image
            }
        }
    }
}

private enum LibraryArtworkPlaceholder {
    static let album = NSImage(systemSymbolName: "music.note", accessibilityDescription: "No album artwork")?
        .withSymbolConfiguration(.init(pointSize: 42, weight: .regular))
    static let artist = NSImage(systemSymbolName: "music.mic", accessibilityDescription: "No artist artwork")?
        .withSymbolConfiguration(.init(pointSize: 17, weight: .regular))
}

/// AppKit may stretch an arranged artwork view vertically to match its text
/// column. Keep the visible image square inside whatever frame it receives.
final class SquareArtworkView: NSView {
    private let imageView = NSImageView()
    private let alignTop: Bool

    var image: NSImage? {
        get { imageView.image }
        set { imageView.image = newValue }
    }
    var imageScaling: NSImageScaling {
        get { imageView.imageScaling }
        set { imageView.imageScaling = newValue }
    }

    init(cornerRadius: CGFloat, alignTop: Bool = false) {
        self.alignTop = alignTop
        super.init(frame: .zero)
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = cornerRadius
        imageView.layer?.masksToBounds = true
        imageView.layer?.backgroundColor = NSColor.quaternaryLabelColor.cgColor
        imageView.contentTintColor = .tertiaryLabelColor
        imageView.autoresizingMask = []
        addSubview(imageView)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let side = min(bounds.width, bounds.height)
        imageView.frame = NSRect(x: (bounds.width - side) / 2,
                                 y: alignTop ? bounds.height - side : (bounds.height - side) / 2,
                                 width: side, height: side)
    }
}

private final class GalleryMenuTarget: NSObject {
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func invoke() { action() }
}
