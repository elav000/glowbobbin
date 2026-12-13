import AppKit

private final class RemoteTrackTableView: NSTableView {
    var onReturn: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if (event.keyCode == 36 || event.keyCode == 76), !selectedRowIndexes.isEmpty,
           event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            onReturn?()
            return
        }
        super.keyDown(with: event)
    }
}

private final class RemoteCollectionView: NSCollectionView {
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let index = indexPathForItem(at: convert(event.locationInWindow, from: nil)) else { return nil }
        if !selectionIndexPaths.contains(index) {
            selectionIndexPaths = [index]
        }
        return super.menu(for: event)
    }
}

/// A live file browser for choosing Jellyfin music to save in GlowBobbin's Library.
final class JellyfinRemoteBrowserWindowController: NSWindowController,
    NSCollectionViewDataSource, NSCollectionViewDelegate, NSTableViewDataSource,
    NSTableViewDelegate, NSSearchFieldDelegate, NSMenuItemValidation {
    private enum ViewMode: Int {
        case songs, artists, albums, playlists, folders
        var title: String {
            switch self {
            case .songs: return "Songs"
            case .artists: return "Artists"
            case .albums: return "Albums"
            case .playlists: return "Playlists"
            case .folders: return "Libraries"
            }
        }
        var galleryMode: LibraryViewMode? {
            switch self {
            case .artists: return .artists
            case .albums: return .albums
            default: return nil
            }
        }
    }
    fileprivate enum Entry {
        case library(JellyfinClient.MusicLibrary)
        case item(JellyfinClient.CatalogItem)

        var id: String {
            switch self { case .library(let value): return value.id
            case .item(let value): return value.id }
        }
        var name: String {
            switch self { case .library(let value): return value.name
            case .item(let value): return value.name ?? "Untitled" }
        }
        var isContainer: Bool {
            switch self {
            case .library: return true
            case .item(let value): return value.isFolder == true || value.kind?.lowercased() != "audio"
            }
        }
        var browseRank: Int {
            switch self {
            case .library: return 0
            case .item(let value):
                switch value.kind?.lowercased() {
                case "folder": return 0
                case "musicartist": return 1
                case "musicalbum": return 2
                default: return value.isFolder == true ? 0 : 3
                }
            }
        }
        var detail: String {
            switch self {
            case .library: return "Music library"
            case .item(let value):
                switch value.kind?.lowercased() {
                case "musicartist": return "Artist"
                case "musicalbum": return value.albumArtist ?? value.artists?.first ?? "Album"
                default: return "Folder"
                }
            }
        }
        var item: JellyfinClient.CatalogItem? {
            if case .item(let value) = self { return value }
            return nil
        }
        func artworkRow(sourceID: UUID) -> LibraryRow? {
            guard let item else { return nil }
            let reference = TrackReference.jellyfin(sourceID: sourceID, itemID: item.id)
            let stream = item.mediaSources?.first?.mediaStreams?.first { $0.type?.lowercased() == "audio" }
            var row = LibraryRow(path: reference.playlistEntry, root: sourceID.uuidString,
                filename: name, artist: item.artists?.first, albumArtist: item.albumArtist,
                album: item.album, title: name, trackNo: item.indexNumber,
                discNo: item.parentIndexNumber, year: item.productionYear,
                genre: item.genres?.first,
                duration: item.runTimeTicks.map { Double($0) / 10_000_000 },
                size: item.mediaSources?.first?.size ?? 0, mtime: 0, tagsRead: 1,
                bitrate: stream?.bitRate.map { $0 / 1000 }, sampleRate: stream?.sampleRate,
                channels: stream?.channels, bitDepth: stream?.bitDepth,
                codec: stream?.codec?.uppercased(), bpm: nil, key: nil,
                remoteReference: reference, albumItemID: item.albumID,
                albumImageTag: item.albumPrimaryImageTag,
                primaryImageTag: item.imageTags?["Primary"] ?? nil)
            if JellyfinRemoteBrowserWindowController.samplePreview {
                row.remoteReference = nil
                row.path = "/private/tmp/glowbobbin-preview-\(item.id).mp3"
            }
            return row
        }
    }
    private struct Location { let id: String; let name: String }
    private static let samplePreview = ProcessInfo.processInfo.environment["GLOWBOBBIN_REMOTE_SAMPLE"] == "1" &&
        ProcessInfo.processInfo.environment["GLOWBOBBIN_REMOTE_RENDER"] != nil

    weak var presentationWindow: NSWindow?
    var onManageServer: (() -> Void)?
    var onSourceNamesChanged: (() -> Void)?
    private let nicknameField = NSTextField(string: "")
    private let serverAddress = NSTextField(wrappingLabelWithString: "")
    private let saveNicknameButton = NSButton(title: "Save Name", target: nil, action: nil)
    private let managementPicker = NSPopUpButton()
    private let managementMessage = NSTextField(wrappingLabelWithString: "")
    lazy var serverManagementView: NSView = {
        let heading = NSTextField(labelWithString: "Jellyfin servers")
        heading.font = .systemFont(ofSize: 18, weight: .semibold)
        managementPicker.target = self
        managementPicker.action = #selector(managementSourceChanged)
        let buttons = NSStackView(views: [connectButton, signOutButton])
        let sessionRow = NSStackView(views: [sessionButton, playIDButton, connectionStatus])
        sessionRow.orientation = .horizontal
        sessionRow.spacing = 10
        buttons.orientation = .horizontal
        buttons.spacing = 8
        nicknameField.placeholderString = "Server nickname"
        nicknameField.setAccessibilityLabel("Server nickname")
        nicknameField.widthAnchor.constraint(equalToConstant: 260).isActive = true
        saveNicknameButton.target = self
        saveNicknameButton.action = #selector(saveNickname)
        let nameRow = NSStackView(views: [NSTextField(labelWithString: "Nickname:"), nicknameField, saveNicknameButton])
        nameRow.orientation = .horizontal
        nameRow.spacing = 8
        serverAddress.font = .systemFont(ofSize: 12)
        serverAddress.textColor = .secondaryLabelColor
        serverAddress.isSelectable = true
        let stack = NSStackView(views: [heading, managementPicker, serverAddress, nameRow, buttons, sessionRow, managementMessage])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        managementMessage.textColor = .secondaryLabelColor
        managementMessage.preferredMaxLayoutWidth = 500
        syncManagementPicker()
        onNavigationChanged?()
        return stack
    }()

    @objc private func saveNickname() {
        guard var source = currentSource else { return }
        let name = nicknameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        source.nickname = name.isEmpty ? nil : name
        do {
            try JellyfinSourceStore.save(source)
            sourcePicker.selectedItem?.title = source.displayName
            syncManagementPicker()
            onNavigationChanged?()
            onSourceNamesChanged?()
            managementMessage.stringValue = "Server name saved."
        } catch {
            managementMessage.stringValue = "Could not save the server name. Please try again."
        }
    }

    private func syncManagementPicker() {
        nicknameField.stringValue = currentSource?.nickname ?? ""
        nicknameField.isEnabled = currentSource != nil
        saveNicknameButton.isEnabled = currentSource != nil
        serverAddress.stringValue = currentSource.map { "Address: \($0.serverURL.absoluteString)" } ?? ""
        managementPicker.removeAllItems()
        for item in sourcePicker.itemArray {
            managementPicker.menu?.addItem(NSMenuItem(title: item.title, action: nil, keyEquivalent: ""))
            managementPicker.lastItem?.representedObject = item.representedObject
            managementPicker.lastItem?.image = item.image
        }
        if sourcePicker.indexOfSelectedItem >= 0 {
            managementPicker.selectItem(at: sourcePicker.indexOfSelectedItem)
        }
    }

    @objc private func managementSourceChanged() {
        sourcePicker.selectItem(at: managementPicker.indexOfSelectedItem)
        sourceChanged()
    }

    var onDownload: (([LibraryRow]) -> Void)?
    var onRemoveDownload: (([LibraryRow]) -> Void)?
    var downloadState: (([LibraryRow]) -> String)?
    func refreshDownloads() {
        gallery.refreshActions()
        table.reloadData()
    }

    private let database: LibraryDatabase
    private let tokenLoader: (UUID, String) throws -> String?
    private let onConnect: () -> Void
    private let onAdded: (UUID) -> Void
    private let onPlay: ([LibraryRow]) -> Void
    private let onPlayNext: ([LibraryRow]) -> Void
    private let onQueue: ([LibraryRow]) -> Void
    private let onPlayItem: (JellyfinSource) -> Void
    private let onSignOut: (JellyfinSource) -> Void
    private let artwork = LibraryArtworkResolver()
    private let playlistCache = JellyfinPlaylistCache()
    private let headingLabel = NSTextField(labelWithString: "Songs")
    private let sourcePicker = NSPopUpButton()
    private let backButton = NSButton(title: "‹ Back", target: nil, action: nil)
    private let openButton = NSButton(title: "Open", target: nil, action: nil)
    private let locationLabel = NSTextField(labelWithString: "Music Libraries")
    private let viewSelector = NSSegmentedControl(labels: ["Songs", "Artists", "Albums", "Playlists", "Libraries"],
                                                  trackingMode: .selectOne, target: nil, action: nil)
    private let libraryFilterLabel = NSTextField(labelWithString: "Music library:")
    private let libraryFilter = NSPopUpButton()
    private let searchField = NSSearchField()
    private let gallery = LibraryGalleryView(frame: .zero)
    private let playlistBrowser = JellyfinPlaylistBrowserView(frame: .zero)
    private let grid = RemoteCollectionView()
    private let gridScroll = NSScrollView()
    private let gridCard = NSView()
    private let table = RemoteTrackTableView()
    private let tableScroll = NSScrollView()
    private let tableCard = NSView()
    private let results = NSStackView()
    private var collapsedNavigationHeight: NSLayoutConstraint!
    private var connectionMessageHeight: NSLayoutConstraint!
    private let collectionsHeading = NSTextField(labelWithString: "Folders, Artists & Albums")
    private let tracksHeading = NSTextField(labelWithString: "Loose Tracks")
    private var tableHeight: NSLayoutConstraint!
    private let status = NSTextField(labelWithString: "")
    private var statusHeight: NSLayoutConstraint!
    private var statusText = "" {
        didSet {
            status.stringValue = statusText
            status.isHidden = statusText.isEmpty
            statusHeight.constant = statusText.isEmpty ? 0 : 16
        }
    }
    private let queueButton = NSButton(title: "Add to Playlist", target: nil, action: nil)
    private let addButton = NSButton(title: "Save to My Library", target: nil, action: nil)
    private let connectButton = NSButton(title: "Connect Server…", target: nil, action: nil)
    private let connectionStatus = NSTextField(labelWithString: "")
    private let sessionButton = NSButton(title: "Connect", target: nil, action: nil)
    private let playIDButton = NSButton(title: "Play by ID…", target: nil, action: nil)
    private let signOutButton = NSButton(title: "Sign Out", target: nil, action: nil)
    private var resultsActionsConstraint: NSLayoutConstraint!
    private var resultsCompactConstraint: NSLayoutConstraint!
    private let connectionMessage = NSTextField(labelWithString: "")
    private var containers: [Entry] = []
    private var songs: [Entry] = []
    private var pendingShortcut: MusicShortcut?
    func captureShortcut() -> MusicShortcut? {
        guard let source = currentSource else { return nil }
        var shortcut = MusicShortcut(name: "\(source.displayName) · \(viewMode.title)", remote: true,
            sourceID: source.id, category: viewMode.rawValue)
        shortcut.libraryID = selectedLibraryID
        if let name = musicLibraries.first(where: { $0.id == selectedLibraryID })?.name {
            shortcut.name = "\(name) · \(viewMode.title)"
        }
        shortcut.query = searchField.stringValue
        shortcut.sort = sortColumnID
        shortcut.ascending = sortAscending
        shortcut.artist = gallery.shortcutArtist
        shortcut.album = gallery.shortcutAlbum
        shortcut.albumArtist = gallery.shortcutAlbumArtist
        shortcut.playlistID = playlistBrowser.selectedPlaylistID
        shortcut.folders = locations.map { .init(id: $0.id, name: $0.name) }
        return shortcut
    }

    func restoreShortcut(_ shortcut: MusicShortcut) {
        guard let id = shortcut.sourceID else { return }
        if isSidebarSourceConnected(id.uuidString),
           captureShortcut()?.hasSameDestination(as: shortcut) == true {
            return
        }
        selectSidebarSource(id.uuidString)
        // Set the destination before connecting so async requests use the saved view.
        viewMode = ViewMode(rawValue: shortcut.category) ?? .albums
        viewSelector.selectedSegment = viewMode.rawValue
        searchField.stringValue = shortcut.query
        musicQuery = shortcut.query
        folderQuery = shortcut.query
        playlistQuery = shortcut.query
        sortColumnID = shortcut.sort
        sortAscending = shortcut.ascending
        locations = shortcut.folders.map { Location(id: $0.id, name: $0.name) }
        pendingShortcut = shortcut
        selectedLibraryID = shortcut.libraryID
        updateLibraryFilter()
        updateModeVisibility()
        if !isSidebarSourceConnected(id.uuidString) { connectSelectedServer() }
        else if viewMode == .folders { loadLocation() }
        else if viewMode == .playlists { loadPlaylists() }
        else { loadCatalog() }
        if activeToken == nil, !Self.samplePreview, viewMode.galleryMode != nil || viewMode == .songs,
           let source = currentSource, let userID = source.userID {
            let generation = catalogGeneration
            Task { [weak self] in
                let cached = await Task.detached { JellyfinCatalogCache().load(source: source, userID: userID) }.value
                await MainActor.run {
                    guard let self, let cached, self.catalogGeneration == generation,
                          self.activeToken == nil, self.currentSource?.id == source.id else { return }
                    self.musicLibraries = cached.libraries ?? []
                    self.selectedLibraryID = shortcut.libraryID
                    self.updateLibraryFilter()
                    self.catalogItems = cached.items
                    self.catalogRows = cached.items.compactMap { Entry.item($0).artworkRow(sourceID: source.id) }
                    self.catalogByID = Dictionary(uniqueKeysWithValues: cached.items.map { ($0.id, $0) })
                    self.catalogSourceID = source.id
                    self.catalogIsLoading = false
                    self.filterCatalog()
                    self.statusText += " Disconnected · Use the sidebar icon to retry."
                }
            }
        }
    }

    private func restoreShortcutDetail() {
        guard let shortcut = pendingShortcut else { return }
        if let artist = shortcut.artist { gallery.selectArtist(named: artist) }
        if let album = shortcut.album { gallery.selectAlbum(named: album, artist: shortcut.albumArtist) }
        if !catalogIsLoading && !catalogIsRefreshing && !catalogRows.isEmpty { pendingShortcut = nil }
    }

    var onNavigationChanged: (() -> Void)?
    var navigationCategory: Int { viewMode.rawValue }
    var sidebarSources: [(String, String)] {
        sourcePicker.itemArray.compactMap { item in
            guard let id = item.representedObject as? String else { return nil }
            return (item.title, id)
        }
    }
    func isSidebarSourceConnected(_ id: String) -> Bool {
        activeSourceID?.uuidString == id && (activeToken != nil || Self.samplePreview)
    }
    var sidebarSourceID: String? { sourcePicker.selectedItem?.representedObject as? String }
    func selectSidebarSource(_ id: String) {
        guard id != sidebarSourceID,
              let item = sourcePicker.itemArray.first(where: { $0.representedObject as? String == id }) else { return }
        sourcePicker.select(item)
        sourceChanged()
        onNavigationChanged?()
    }
    private var usesSidebarNavigation = false
    var sidebarFilter: NSPopUpButton { libraryFilter }
    var showsSidebarFilter: Bool { viewMode != .folders && viewMode != .playlists }
    func useSidebarNavigation() {
        usesSidebarNavigation = true
        libraryFilterLabel.isHidden = true
        sourcePicker.isHidden = true
        for constraint in sourcePicker.constraints where constraint.firstAttribute == .width {
            constraint.isActive = false
        }
        sourcePicker.widthAnchor.constraint(equalToConstant: 0).isActive = true
        viewSelector.isHidden = true
        viewSelector.widthAnchor.constraint(equalToConstant: 0).isActive = true
        viewSelector.heightAnchor.constraint(equalToConstant: 0).isActive = true
    }
    func selectNavigationCategory(_ category: Int) {
        guard ViewMode(rawValue: category) != nil, category != viewMode.rawValue else { return }
        viewSelector.selectedSegment = category
        viewChanged()
    }
    private var viewMode: ViewMode = {
        switch ProcessInfo.processInfo.environment["GLOWBOBBIN_REMOTE_VIEW"]?.lowercased() {
        case "artists": return .artists
        case "albums": return .albums
        case "playlists": return .playlists
        case "folders", "libraries": return .folders
        default: return .songs
        }
    }()
    private var musicQuery = ""
    private var folderQuery = ""
    private var playlistQuery = ""
    private var playlistListTask: Task<Void, Never>?
    private var playlistEntryTask: Task<Void, Never>?
    private var playlistGeneration = 0
    private var playlistEntryGeneration = 0
    private var catalogSourceID: UUID?
    private var catalogItems: [JellyfinClient.CatalogItem] = []
    private var catalogRows: [LibraryRow] = []
    private var catalogByID: [String: JellyfinClient.CatalogItem] = [:]
    private var musicLibraries: [JellyfinClient.MusicLibrary] = []
    private var catalogLibraryFailures: [String: String] = [:]
    private var previewSource: JellyfinSource?
    private var selectedLibraryID: String?
    private var catalogTask: Task<Void, Never>?
    private var catalogGeneration = 0
    private var catalogIsLoading = false
    private var catalogIsRefreshing = false
    private var catalogRefreshPolicy = JellyfinCatalogRefreshPolicy()
    private var locations: [Location] = []
    private var requestTask: Task<Void, Never>?
    private var requestGeneration = 0
    private var activeSourceID: UUID?
    private var activeToken: String?
    private var isAdding = false
    private var sortColumnID = "title"
    private var sortAscending = true
    private var previewDepth = Int(ProcessInfo.processInfo.environment["GLOWBOBBIN_REMOTE_PREVIEW_DEPTH"] ?? "0") ?? 0
    private var previewPath = (ProcessInfo.processInfo.environment["GLOWBOBBIN_REMOTE_PREVIEW_PATH"] ?? "")
        .split(separator: "/").map(String.init)

    init(database: LibraryDatabase, initialSourceID: UUID? = nil,
         tokenLoader: @escaping (UUID, String) throws -> String? = {
             try JellyfinTokenStore.load(sourceID: $0, userID: $1)
         }, onConnect: @escaping () -> Void,
         onAdded: @escaping (UUID) -> Void, onPlay: @escaping ([LibraryRow]) -> Void,
         onPlayNext: @escaping ([LibraryRow]) -> Void,
         onQueue: @escaping ([LibraryRow]) -> Void,
         onPlayItem: @escaping (JellyfinSource) -> Void,
         onSignOut: @escaping (JellyfinSource) -> Void) {
        self.database = database
        self.tokenLoader = tokenLoader
        self.onConnect = onConnect
        self.onAdded = onAdded
        self.onPlay = onPlay
        self.onPlayNext = onPlayNext
        self.onQueue = onQueue
        self.onPlayItem = onPlayItem
        self.onSignOut = onSignOut
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 650),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = "Remote Servers"
        window.contentMinSize = NSSize(width: 660, height: 440)
        window.center()
        super.init(window: window)
        buildLayout()
        refreshSources(select: initialSourceID)
        if let query = ProcessInfo.processInfo.environment["GLOWBOBBIN_REMOTE_QUERY"], !query.isEmpty {
            searchField.stringValue = query
            if viewMode == .folders { folderQuery = query; loadLocation() }
            else if viewMode == .playlists { playlistQuery = query; playlistBrowser.filter(query) }
            else { musicQuery = query; filterCatalog() }
        }
    }

    required init?(coder: NSCoder) { fatalError() }
    deinit {
        requestTask?.cancel()
        catalogTask?.cancel()
        playlistListTask?.cancel()
        playlistEntryTask?.cancel()
    }

    private func installCard(_ card: NSView, scroll: NSScrollView) {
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

    private func buildLayout() {
        guard let content = window?.contentView else { return }
        headingLabel.font = .systemFont(ofSize: 27, weight: .bold)
        let subtitle = NSTextField(labelWithString: "Remote catalog · Play directly, or explicitly save music to My Library.")
        subtitle.textColor = .secondaryLabelColor
        subtitle.font = .systemFont(ofSize: 12)
        sourcePicker.target = self
        sourcePicker.action = #selector(sourceChanged)
        viewSelector.selectedSegment = viewMode.rawValue
        viewSelector.target = self
        viewSelector.action = #selector(viewChanged)
        libraryFilterLabel.font = .systemFont(ofSize: 12)
        libraryFilterLabel.textColor = .secondaryLabelColor
        libraryFilter.target = self
        libraryFilter.action = #selector(libraryFilterChanged)
        updateLibraryFilter()
        connectButton.target = self
        connectButton.action = #selector(connectServer)
        connectionStatus.textColor = .secondaryLabelColor
        connectionStatus.font = .systemFont(ofSize: 12)
        sessionButton.target = self
        sessionButton.action = #selector(connectSelectedServer)
        playIDButton.target = self
        playIDButton.action = #selector(playItemByID)
        signOutButton.target = self
        signOutButton.action = #selector(signOutSelectedServer)
        signOutButton.toolTip = "Sign out of this server"
        connectionMessage.font = .systemFont(ofSize: 11)
        connectionMessage.textColor = .systemOrange
        connectionMessage.lineBreakMode = .byTruncatingTail
        connectionMessage.isHidden = true
        backButton.target = self
        backButton.action = #selector(goBack)
        backButton.isEnabled = false
        openButton.target = self
        openButton.action = #selector(openSelected)
        openButton.isEnabled = false
        locationLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        locationLabel.lineBreakMode = .byTruncatingMiddle
        searchField.placeholderString = "Search all music libraries"
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(searchSubmitted)
        searchField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addButton.target = self
        addButton.action = #selector(addSelected)
        addButton.isEnabled = false
        queueButton.target = self
        queueButton.action = #selector(queueSelected)
        queueButton.isEnabled = false
        status.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: 12)
        status.lineBreakMode = .byTruncatingTail
        status.isHidden = true
        gallery.remoteImportMode = true
        gallery.isInLibrary = { [weak self] rows in
            self?.database.containsRemoteItems(rows.compactMap(\.remoteReference)) ?? false
        }
        gallery.onRemove = { [weak self] rows in
            guard let self, self.database.removeRemoteItems(rows.compactMap(\.remoteReference)) else { return }
            self.gallery.refreshActions()
            if let source = self.currentSource { self.onAdded(source.id) }
        }
        gallery.onDownload = { [weak self] rows in self?.downloadRows(rows) }
        gallery.onRemoveDownload = { [weak self] rows in self?.onRemoveDownload?(rows) }
        gallery.downloadState = { [weak self] rows in
            if Self.samplePreview { return ProcessInfo.processInfo.environment["GLOWBOBBIN_REMOTE_DOWNLOAD_PREVIEW"] ?? "Download" }
            return self?.downloadState?(rows) ?? ""
        }
        gallery.onAdd = { [weak self] rows, play in
            if play { self?.playRows(rows) }
            else { self?.saveRows(rows) }
        }
        gallery.onPlayNext = { [weak self] rows in self?.playRowsNext(rows) }
        gallery.onQueue = { [weak self] rows in self?.queueRows(rows) }
        gallery.onAddToServerPlaylist = { [weak self] rows in
            self?.addToServerPlaylist(rows: rows)
        }
        gallery.onSelection = { [weak self] in self?.updateSelection() }
        gallery.isHidden = true
        playlistBrowser.onSelectPlaylist = { [weak self] playlist in
            self?.loadPlaylistEntries(playlist)
        }
        playlistBrowser.onPlay = { [weak self] rows in self?.playRows(rows) }
        playlistBrowser.onQueue = { [weak self] rows in self?.queueRows(rows) }
        playlistBrowser.onMove = { [weak self] entryID, index in
            self?.movePlaylistEntry(entryID, to: index)
        }
        playlistBrowser.onRemove = { [weak self] entryIDs in
            self?.removePlaylistEntries(entryIDs)
        }
        playlistBrowser.isHidden = true

        let flow = NSCollectionViewFlowLayout()
        flow.itemSize = NSSize(width: 148, height: 190)
        flow.minimumInteritemSpacing = 14
        flow.minimumLineSpacing = 18
        flow.sectionInset = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        grid.collectionViewLayout = flow
        grid.dataSource = self
        grid.delegate = self
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.register(JellyfinRemoteCard.self, forItemWithIdentifier: JellyfinRemoteCard.reuseID)
        let cardMenu = NSMenu()
        cardMenu.addItem(withTitle: "Add to Jellyfin Playlist…",
                         action: #selector(contextAddCardsToServerPlaylist), keyEquivalent: "")
        cardMenu.items.forEach { $0.target = self }
        grid.menu = cardMenu
        let doubleClick = NSClickGestureRecognizer(target: self, action: #selector(openClickedCard(_:)))
        doubleClick.numberOfClicksRequired = 2
        grid.addGestureRecognizer(doubleClick)
        gridScroll.documentView = grid
        gridScroll.hasVerticalScroller = true
        gridScroll.drawsBackground = false
        installCard(gridCard, scroll: gridScroll)

        LibraryTrackTable.configure(table, remotePicker: true)
        table.usesAlternatingRowBackgroundColors = false
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(playClickedTrack)
        table.onReturn = { [weak self] in self?.queueSelected() }
        table.autosaveName = "GlowBobbinRemoteTrackColumns"
        table.autosaveTableColumns = true
        table.allowsColumnReordering = true
        table.allowsColumnResizing = true
        table.headerView?.menu = LibraryTrackTable.columnMenu(for: table)
        table.setDraggingSourceOperationMask(.copy, forLocal: true)
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        let trackMenu = NSMenu()
        trackMenu.addItem(withTitle: "Play Now", action: #selector(contextPlayNow), keyEquivalent: "")
        trackMenu.addItem(withTitle: "Play Next", action: #selector(contextPlayNext), keyEquivalent: "")
        trackMenu.addItem(withTitle: "Add to Playlist", action: #selector(contextQueue), keyEquivalent: "")
        trackMenu.addItem(.separator())
        trackMenu.addItem(withTitle: "Play Album", action: #selector(contextPlayAlbum), keyEquivalent: "")
        trackMenu.addItem(withTitle: "Play Artist", action: #selector(contextPlayArtist), keyEquivalent: "")
        trackMenu.addItem(withTitle: "Add Album to Playlist", action: #selector(contextQueueAlbum), keyEquivalent: "")
        trackMenu.addItem(.separator())
        trackMenu.addItem(withTitle: "Add to Jellyfin Playlist…", action: #selector(contextAddToServerPlaylist), keyEquivalent: "")
        trackMenu.addItem(withTitle: "Add Album to Jellyfin Playlist…", action: #selector(contextAddAlbumToServerPlaylist), keyEquivalent: "")
        trackMenu.addItem(withTitle: "Add Artist to Jellyfin Playlist…", action: #selector(contextAddArtistToServerPlaylist), keyEquivalent: "")
        trackMenu.addItem(.separator())
        trackMenu.addItem(withTitle: "Add to GlowBobbin Library", action: #selector(contextSave), keyEquivalent: "")
        trackMenu.addItem(.separator())
        trackMenu.addItem(withTitle: "Download", action: #selector(contextDownload), keyEquivalent: "")
        trackMenu.addItem(withTitle: "Remove Download", action: #selector(contextRemoveDownload), keyEquivalent: "")
        trackMenu.items.forEach { $0.target = self }
        table.menu = trackMenu
        tableScroll.documentView = table
        tableScroll.hasVerticalScroller = true
        tableScroll.hasHorizontalScroller = true
        tableScroll.autohidesScrollers = true
        tableScroll.drawsBackground = false
        installCard(tableCard, scroll: tableScroll)

        results.orientation = .vertical
        results.spacing = 8
        results.distribution = .fill
        for heading in [collectionsHeading, tracksHeading] {
            heading.font = .systemFont(ofSize: 13, weight: .semibold)
            heading.textColor = .secondaryLabelColor
        }
        results.addArrangedSubview(collectionsHeading)
        results.addArrangedSubview(gridCard)
        results.addArrangedSubview(tracksHeading)
        results.addArrangedSubview(tableCard)
        tableHeight = tableCard.heightAnchor.constraint(equalToConstant: 80)
        collapsedNavigationHeight = backButton.heightAnchor.constraint(equalToConstant: 0)
        connectionMessageHeight = connectionMessage.heightAnchor.constraint(equalToConstant: 0)
        statusHeight = status.heightAnchor.constraint(equalToConstant: 0)

        for view in [headingLabel, subtitle, sourcePicker, viewSelector,
                     libraryFilterLabel, libraryFilter,
                     backButton, openButton, locationLabel, searchField, results, gallery,
                     playlistBrowser,
                     status, queueButton, addButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        resultsActionsConstraint = results.topAnchor.constraint(equalTo: addButton.bottomAnchor, constant: 12)
        resultsCompactConstraint = results.topAnchor.constraint(equalTo: backButton.bottomAnchor, constant: 12)
        NSLayoutConstraint.activate([
            headingLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            headingLabel.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            subtitle.leadingAnchor.constraint(equalTo: headingLabel.leadingAnchor),
            subtitle.topAnchor.constraint(equalTo: headingLabel.bottomAnchor, constant: 3),
            subtitle.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -20),
            sourcePicker.leadingAnchor.constraint(equalTo: headingLabel.leadingAnchor),
            sourcePicker.topAnchor.constraint(equalTo: subtitle.bottomAnchor, constant: 14),
            sourcePicker.widthAnchor.constraint(greaterThanOrEqualToConstant: 160),
            sourcePicker.widthAnchor.constraint(lessThanOrEqualToConstant: 300),
            viewSelector.leadingAnchor.constraint(equalTo: headingLabel.leadingAnchor),
            viewSelector.topAnchor.constraint(equalTo: subtitle.bottomAnchor, constant: 6),
            libraryFilter.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            libraryFilter.centerYAnchor.constraint(equalTo: viewSelector.centerYAnchor),
            libraryFilter.widthAnchor.constraint(equalToConstant: 190),
            libraryFilterLabel.trailingAnchor.constraint(equalTo: libraryFilter.leadingAnchor, constant: -8),
            libraryFilterLabel.centerYAnchor.constraint(equalTo: libraryFilter.centerYAnchor),
            libraryFilterLabel.leadingAnchor.constraint(greaterThanOrEqualTo: viewSelector.trailingAnchor,
                                                        constant: 12),
            backButton.leadingAnchor.constraint(equalTo: headingLabel.leadingAnchor),
            backButton.topAnchor.constraint(equalTo: viewSelector.bottomAnchor, constant: 6),
            locationLabel.leadingAnchor.constraint(equalTo: backButton.trailingAnchor, constant: 12),
            locationLabel.centerYAnchor.constraint(equalTo: backButton.centerYAnchor),
            locationLabel.trailingAnchor.constraint(lessThanOrEqualTo: openButton.leadingAnchor, constant: -12),
            openButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            openButton.centerYAnchor.constraint(equalTo: backButton.centerYAnchor),
            searchField.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            searchField.centerYAnchor.constraint(equalTo: headingLabel.centerYAnchor),
            searchField.widthAnchor.constraint(equalToConstant: 240),
            searchField.leadingAnchor.constraint(greaterThanOrEqualTo: headingLabel.trailingAnchor, constant: 20),
            queueButton.trailingAnchor.constraint(equalTo: addButton.leadingAnchor, constant: -10),
            queueButton.centerYAnchor.constraint(equalTo: addButton.centerYAnchor),
            queueButton.heightAnchor.constraint(equalToConstant: 32),
            addButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            addButton.topAnchor.constraint(equalTo: backButton.bottomAnchor, constant: 10),
            addButton.heightAnchor.constraint(equalToConstant: 32),
            status.leadingAnchor.constraint(equalTo: headingLabel.leadingAnchor),
            status.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            status.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
            statusHeight,
            results.leadingAnchor.constraint(equalTo: headingLabel.leadingAnchor),
            results.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            resultsActionsConstraint,
            results.bottomAnchor.constraint(equalTo: status.topAnchor, constant: -8),
            gallery.leadingAnchor.constraint(equalTo: results.leadingAnchor),
            gallery.trailingAnchor.constraint(equalTo: results.trailingAnchor),
            gallery.topAnchor.constraint(equalTo: results.topAnchor),
            gallery.bottomAnchor.constraint(equalTo: results.bottomAnchor),
            playlistBrowser.leadingAnchor.constraint(equalTo: results.leadingAnchor),
            playlistBrowser.trailingAnchor.constraint(equalTo: results.trailingAnchor),
            playlistBrowser.topAnchor.constraint(equalTo: results.topAnchor),
            playlistBrowser.bottomAnchor.constraint(equalTo: results.bottomAnchor),
            gridCard.widthAnchor.constraint(equalTo: results.widthAnchor),
            tableCard.widthAnchor.constraint(equalTo: results.widthAnchor)
        ])
        showResults()
        updateModeVisibility()
    }

    private func showResults() {
        let isFolderView = viewMode == .folders
        let hasContainers = isFolderView && !containers.isEmpty
        let hasSongs = isFolderView ? !songs.isEmpty : viewMode == .songs
        tableHeight.isActive = hasContainers && hasSongs
        tableHeight.constant = min(260, CGFloat(songs.count) * table.rowHeight +
            (table.headerView?.frame.height ?? 28) + 8)
        collectionsHeading.isHidden = !hasContainers
        gridCard.isHidden = !hasContainers
        tracksHeading.isHidden = !isFolderView || !hasSongs
        tableCard.isHidden = !hasSongs
        grid.reloadData()
        table.reloadData()
        updateSelection()
    }

    private func updateModeVisibility() {
        headingLabel.stringValue = viewMode == .folders ? "Folders" : viewMode.title
        onNavigationChanged?()
        let folders = viewMode == .folders
        let playlists = viewMode == .playlists
        libraryFilterLabel.isHidden = usesSidebarNavigation || folders || playlists
        if !usesSidebarNavigation { libraryFilter.isHidden = folders || playlists }
        collapsedNavigationHeight.isActive = !folders
        backButton.isHidden = !folders
        locationLabel.isHidden = !folders
        openButton.isHidden = !folders
        gallery.isHidden = viewMode.galleryMode == nil
        playlistBrowser.isHidden = !playlists
        results.isHidden = viewMode.galleryMode != nil || playlists
        if folders {
            searchField.placeholderString = locations.isEmpty ? "Search all music libraries" :
                "Search this location and subfolders"
        } else if playlists {
            searchField.placeholderString = "Find playlists…"
        } else {
            searchField.placeholderString = viewMode == .songs ? "Filter songs…" :
                (viewMode == .artists ? "Find artists…" : "Find albums…")
        }
        showResults()
        updateSelection()
    }

    private func updateLibraryFilter() {
        libraryFilter.removeAllItems()
        libraryFilter.addItem(withTitle: "All Libraries")
        for library in musicLibraries.sorted(by: {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }) {
            let title = catalogLibraryFailures[library.id] == nil
                ? library.name : "\(library.name) ⚠︎"
            libraryFilter.addItem(withTitle: title)
            libraryFilter.lastItem?.representedObject = library.id
        }
        if Self.samplePreview, let preview = ProcessInfo.processInfo.environment["GLOWBOBBIN_REMOTE_LIBRARY"],
           let library = musicLibraries.first(where: { $0.name == preview }) {
            selectedLibraryID = library.id
        }
        if let selectedLibraryID,
           let item = libraryFilter.itemArray.first(where: {
               $0.representedObject as? String == selectedLibraryID
           }) {
            libraryFilter.select(item)
        } else {
            if let selectedLibraryID {
                libraryFilter.addItem(withTitle: "Unavailable collection")
                libraryFilter.lastItem?.representedObject = selectedLibraryID
                libraryFilter.selectItem(at: libraryFilter.numberOfItems - 1)
            } else { libraryFilter.selectItem(at: 0) }
        }
    }

    @objc private func libraryFilterChanged() {
        pendingShortcut = nil
        selectedLibraryID = libraryFilter.selectedItem?.representedObject as? String
        filterCatalog()
    }

    func refreshCatalogIfNeeded(at now: Date = Date()) {
        guard viewMode != .folders, viewMode != .playlists, catalogTask == nil,
              activeSourceID == currentSource?.id, activeToken != nil,
              catalogSourceID == currentSource?.id,
              catalogRefreshPolicy.shouldRefresh(at: now) else { return }
        loadCatalog(refreshCurrent: true, at: now)
    }

    private func loadCatalog(refreshCurrent: Bool = false, at now: Date = Date()) {
        guard viewMode != .folders && viewMode != .playlists else { return }
        guard let source = currentSource else {
            updateConnectionButton()
            statusText = ""
            return
        }
        if Self.samplePreview {
            let json = """
            {"Items":[
              {"Id":"sample001","Type":"Audio","Name":"First Light","Artists":["North Coast"],"AlbumArtist":"North Coast","Album":"Blue Hour (Disc 1)","ParentIndexNumber":1,"IndexNumber":1,"RunTimeTicks":2020000000},
              {"Id":"sample002","Type":"Audio","Name":"Waves at Dawn","Artists":["North Coast"],"AlbumArtist":"North Coast","Album":"Blue Hour (Disc 2)","ParentIndexNumber":2,"IndexNumber":1,"RunTimeTicks":2130000000},
              {"Id":"sample003","Type":"Audio","Name":"Evening Walk","Artists":["North Coast"],"AlbumArtist":"North Coast","Album":"Night Drive","IndexNumber":1,"RunTimeTicks":2460000000},
              {"Id":"sample004","Type":"Audio","Name":"City Lights","Artists":["The Satellites"],"AlbumArtist":"The Satellites","Album":"After Dark","IndexNumber":1,"RunTimeTicks":1860000000},
              {"Id":"sample005","Type":"Audio","Name":"Slow Orbit","Artists":["The Satellites"],"AlbumArtist":"The Satellites","Album":"After Dark","IndexNumber":2,"RunTimeTicks":2260000000},
              {"Id":"sample006","Type":"Audio","Name":"Open Road","Artists":["Paper Planes"],"AlbumArtist":"Paper Planes","Album":"Home","IndexNumber":1,"RunTimeTicks":2210000000}
            ]}
            """
            struct PreviewPage: Decodable { let items: [JellyfinClient.CatalogItem]
                enum CodingKeys: String, CodingKey { case items = "Items" } }
            musicLibraries = [
                .init(id: "sampleLibraryA", name: "Music", collectionType: "music"),
                .init(id: "sampleLibraryB", name: "My Creations", collectionType: "music")
            ]
            if let failed = ProcessInfo.processInfo.environment["GLOWBOBBIN_REMOTE_FAILED_LIBRARY"],
               let library = musicLibraries.first(where: { $0.name == failed }) {
                catalogLibraryFailures[library.id] = "HTTP 400"
            }
            updateLibraryFilter()
            catalogItems = ((try? JSONDecoder().decode(PreviewPage.self, from: Data(json.utf8)))?.items ?? [])
                .map { item in
                    var tagged = item
                    tagged.glowBobbinLibraryID = ["sample004", "sample005", "sample006"].contains(item.id)
                        ? "sampleLibraryB" : "sampleLibraryA"
                    return tagged
                }
            catalogRows = catalogItems.compactMap { Entry.item($0).artworkRow(sourceID: source.id) }
            catalogByID = Dictionary(uniqueKeysWithValues: catalogItems.map { ($0.id, $0) })
            catalogSourceID = source.id
            catalogIsLoading = false
            activeSourceID = source.id
            updateConnectionButton()
            setConnectionMessage("")
            filterCatalog()
            if viewMode == .songs,
               let index = Int(ProcessInfo.processInfo.environment["GLOWBOBBIN_REMOTE_SELECTED_ROW"] ?? ""),
               songs.indices.contains(index) {
                table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            }
            return
        }
        guard let userID = source.userID,
              activeSourceID == source.id, let token = activeToken else {
            showDisconnectedStatus()
            return
        }
        let sameSource = catalogSourceID == source.id
        if sameSource && !refreshCurrent {
            filterCatalog()
            return
        }
        if sameSource && catalogTask != nil { return }
        catalogTask?.cancel()
        catalogGeneration += 1
        let generation = catalogGeneration
        catalogSourceID = source.id
        catalogRefreshPolicy.began(at: now)
        catalogIsLoading = catalogItems.isEmpty
        catalogIsRefreshing = !catalogItems.isEmpty
        if !sameSource {
            catalogItems = []
            catalogRows = []
            catalogByID = [:]
            catalogLibraryFailures = [:]
            catalogIsLoading = true
            catalogIsRefreshing = false
        }
        filterCatalog()
        catalogTask = Task { [weak self] in
            do {
                let cache = JellyfinCatalogCache()
                let cached = await Task.detached(priority: .utility) {
                    cache.load(source: source, userID: userID)
                }.value
                try Task.checkCancellation()
                if let cached, !sameSource {
                    let rows = cached.items.compactMap { Entry.item($0).artworkRow(sourceID: source.id) }
                    await MainActor.run {
                        guard let self, self.catalogGeneration == generation else { return }
                        self.musicLibraries = cached.libraries ?? []
                        self.catalogLibraryFailures = cached.failedLibraries ?? [:]
                        self.updateLibraryFilter()
                        self.catalogItems = cached.items
                        self.catalogRows = rows
                        self.catalogByID = Dictionary(uniqueKeysWithValues: cached.items.map { ($0.id, $0) })
                        self.catalogIsLoading = false
                        self.catalogIsRefreshing = true
                        self.filterCatalog()
                    }
                }
                let client = JellyfinClient(source: source)
                let libraries = try await client.musicLibraries(userID: userID, token: token)
                await MainActor.run {
                    guard let self, self.catalogGeneration == generation else { return }
                    self.updateConnectionButton()
                    self.setConnectionMessage("")
                    self.musicLibraries = libraries
                    self.updateLibraryFilter()
                }
                if let cached, !sameSource {
                    // Overlap compensates for timestamp precision, clock skew, and
                    // edits that happened while the previous catalog was paging.
                    let since = cached.fetchedAt.addingTimeInterval(-600)
                    var changes: [JellyfinClient.CatalogItem] = []
                    for library in libraries {
                        do {
                            try Task.checkCancellation()
                            changes += try await client.audioCatalog(libraryID: library.id,
                                userID: userID, token: token, modifiedSince: since)
                        } catch {
                            try Task.checkCancellation()
                            AppLog.write("jellyfin", "Recent music check failed for \(library.name): " +
                                JellyfinCatalogLoader.reason(for: error))
                        }
                    }
                    if !changes.isEmpty {
                        let merged = JellyfinCatalogCache.merging(cached.items, changes: changes)
                        let rows = merged.compactMap { Entry.item($0).artworkRow(sourceID: source.id) }
                        try Task.checkCancellation()
                        await MainActor.run {
                            guard let self, self.catalogGeneration == generation else { return }
                            self.catalogItems = merged
                            self.catalogRows = rows
                            self.catalogByID = Dictionary(uniqueKeysWithValues: merged.map { ($0.id, $0) })
                            self.filterCatalog()
                        }
                    }
                }
                let refreshStartedAt = Date()
                let baseline: [JellyfinClient.CatalogItem]
                if let cached { baseline = cached.items }
                else {
                    baseline = await MainActor.run { self?.catalogItems ?? [] }
                }
                let outcome = try await JellyfinCatalogLoader.load(
                    libraries: libraries, baseline: baseline) { library in
                        do {
                            return try await client.audioCatalog(libraryID: library.id,
                                userID: userID, token: token)
                        } catch JellyfinError.httpStatus(400) {
                            // Jellyfin 12 can retain a deleted view in UserViews,
                            // then answer 400 for its children and 404 for the
                            // view itself. Normalize that stale record to 404.
                            if try await client.musicLibraryExists(
                                libraryID: library.id, userID: userID, token: token) == false {
                                throw JellyfinError.httpStatus(404)
                            }
                            throw JellyfinError.httpStatus(400)
                        }
                    }
                let availableLibraries = libraries.filter {
                    !outcome.missingLibraryIDs.contains($0.id)
                }
                for library in libraries where outcome.missingLibraryIDs.contains(library.id) {
                    AppLog.write("jellyfin", "Removed stale music library \(library.name)")
                }
                for library in libraries where outcome.failures[library.id] != nil {
                    AppLog.write("jellyfin", "Music catalog refresh failed for \(library.name): " +
                        (outcome.failures[library.id] ?? "unexpected response"))
                }
                let rows = outcome.items.compactMap { Entry.item($0).artworkRow(sourceID: source.id) }
                try Task.checkCancellation()
                await MainActor.run {
                    guard let self, self.catalogGeneration == generation else { return }
                    self.catalogItems = outcome.items
                    self.catalogRows = rows
                    self.catalogByID = Dictionary(uniqueKeysWithValues: outcome.items.map { ($0.id, $0) })
                    self.catalogLibraryFailures = outcome.failures
                    self.musicLibraries = availableLibraries
                    self.updateLibraryFilter()
                    self.catalogIsLoading = false
                    self.catalogIsRefreshing = false
                    self.catalogRefreshPolicy.began(at: Date())
                    self.catalogTask = nil
                    self.filterCatalog()
                }
                await Task.detached(priority: .utility) {
                    cache.save(items: outcome.items, source: source, userID: userID,
                               libraries: availableLibraries,
                               failedLibraries: outcome.failures,
                               fetchedAt: refreshStartedAt)
                }.value
            } catch {
                let reason: String
                switch error {
                case JellyfinError.httpStatus(let code): reason = "HTTP \(code)"
                case JellyfinError.network: reason = "network"
                default: reason = "unexpected response"
                }
                AppLog.write("jellyfin", "Music catalog browse failed: \(reason)")
                await MainActor.run {
                    guard let self, self.catalogGeneration == generation else { return }
                    self.updateConnectionButton()
                    self.setConnectionMessage("Could not reach Jellyfin (\(reason)).")
                    self.catalogIsLoading = false
                    self.catalogIsRefreshing = false
                    if self.catalogItems.isEmpty { self.catalogSourceID = nil }
                    self.catalogTask = nil
                    self.statusText = self.catalogItems.isEmpty
                        ? ""
                        : "Showing saved catalog; could not refresh Jellyfin (\(reason))."
                }
            }
        }
    }

    private func filterCatalog() {
        guard viewMode != .folders && viewMode != .playlists else { return }
        if catalogIsLoading {
            songs = []
            showResults()
            statusText = "Loading music from Jellyfin…"
            setConnectionMessage("")
            return
        }
        let query = musicQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filteredItems = catalogItems.filter { item in
            selectedLibraryID == nil || item.glowBobbinLibraryID == selectedLibraryID
        }
        if let galleryMode = viewMode.galleryMode {
            let rows = selectedLibraryID == nil ? catalogRows :
                zip(catalogItems, catalogRows).compactMap { item, row in
                    item.glowBobbinLibraryID == selectedLibraryID ? row : nil
                }
            gallery.reload(rows: rows, query: query, mode: galleryMode)
            restoreShortcutDetail()
            if Self.samplePreview {
                let env = ProcessInfo.processInfo.environment
                if galleryMode == .artists, let name = env["GLOWBOBBIN_REMOTE_ARTIST"] {
                    gallery.selectArtist(named: name)
                } else if galleryMode == .albums, let name = env["GLOWBOBBIN_REMOTE_ALBUM"] {
                    gallery.selectAlbum(named: name)
                }
            }
            let count = gallery.displayedCount
            statusText = "\(count) \(viewMode.title.lowercased()) · Select to play or add to GlowBobbin Library."
            statusText += JellyfinCatalogLoader.statusSuffix(
                failures: catalogLibraryFailures, selectedLibraryID: selectedLibraryID,
                hasVisibleItems: count > 0)
        } else {
            songs = sortedEntries(filteredItems.filter { item in
                guard !query.isEmpty else { return true }
                return [item.name, item.album, item.albumArtist,
                        item.artists?.joined(separator: " ")].compactMap { $0 }
                    .contains { $0.localizedStandardContains(query) }
            }.map(Entry.item))
            showResults()
            statusText = "\(songs.count) songs · Double-click to play; select to add to GlowBobbin Library."
            statusText += JellyfinCatalogLoader.statusSuffix(
                failures: catalogLibraryFailures, selectedLibraryID: selectedLibraryID,
                hasVisibleItems: !songs.isEmpty)
        }
        setConnectionMessage(JellyfinCatalogLoader.connectionMessage(
            libraries: musicLibraries, failures: catalogLibraryFailures,
            selectedLibraryID: selectedLibraryID, hasVisibleItems: !filteredItems.isEmpty))
        if catalogIsRefreshing { statusText += " Refreshing Jellyfin…" }
        updateSelection()
    }

    func refreshSources(select sourceID: UUID? = nil) {
        let previous = sourceID ?? currentSource?.id
        var sources = JellyfinSourceStore.all()
        if Self.samplePreview && sources.isEmpty,
           let url = URL(string: "http://preview.local:8096") {
            let source = JellyfinSource(serverURL: url)
            previewSource = source
            sources = [source]
        }
        sourcePicker.removeAllItems()
        for source in sources {
            sourcePicker.menu?.addItem(NSMenuItem(title: source.displayName, action: nil, keyEquivalent: ""))
            sourcePicker.lastItem?.representedObject = source.id.uuidString
            sourcePicker.lastItem?.image = JellyfinBrandIcon.image
        }
        connectButton.title = sources.isEmpty ? "Connect Server…" : "Add Server…"
        signOutButton.isEnabled = !sources.isEmpty
        if let previous, let item = sourcePicker.itemArray.first(where: {
            $0.representedObject as? String == previous.uuidString
        }) { sourcePicker.select(item) }
        syncManagementPicker()
        onNavigationChanged?()
        searchField.isEnabled = !sources.isEmpty
        locations = []
        searchField.stringValue = ""
        musicQuery = ""
        folderQuery = ""
        playlistQuery = ""
        resetPlaylistBrowsing()
        catalogTask?.cancel()
        requestTask?.cancel()
        catalogTask = nil
        requestTask = nil
        catalogGeneration += 1
        requestGeneration += 1
        activeSourceID = nil
        activeToken = nil
        catalogSourceID = nil
        catalogRefreshPolicy.reset()
        catalogItems = []
        catalogRows = []
        catalogByID = [:]
        musicLibraries = []
        catalogLibraryFailures = [:]
        selectedLibraryID = nil
        updateLibraryFilter()
        catalogIsLoading = false
        catalogIsRefreshing = false
        if Self.samplePreview {
            if viewMode == .folders { loadLocation() }
            else if viewMode == .playlists { loadPlaylists() }
            else { loadCatalog() }
        } else {
            showDisconnectedStatus()
            if viewMode == .playlists { loadPlaylists() }
        }
    }

    private var currentSource: JellyfinSource? {
        guard let id = (sourcePicker.selectedItem?.representedObject as? String)
            .flatMap(UUID.init(uuidString:)) else { return nil }
        return JellyfinSourceStore.source(id: id) ??
            (previewSource?.id == id ? previewSource : nil)
    }

    private func updateConnectionButton() {
        sessionButton.title = activeSourceID != nil && activeSourceID == currentSource?.id
            ? "Disconnect" : "Connect"
        let connected = sessionButton.title == "Disconnect"
        connectionStatus.stringValue = connected ? "Connected" : "Offline · Showing cached music"
        if currentSource == nil { connectionStatus.stringValue = "Add a server in Settings" }
        sessionButton.isEnabled = currentSource != nil
        playIDButton.isEnabled = currentSource != nil
        syncManagementPicker()
        onNavigationChanged?()
        managementMessage.stringValue = connected
            ? "Connected. Browse this server from the sidebar."
            : "Connect here or use the connection icon beside the sidebar source picker."
    }

    private func setConnectionMessage(_ message: String) {
        if !message.isEmpty { managementMessage.stringValue = message }
        connectionMessage.stringValue = message
        connectionMessage.isHidden = message.isEmpty
        connectionMessageHeight.constant = message.isEmpty ? 0 : 16
    }

    private func showDisconnectedStatus() {
        containers = []
        songs = []
        playlistBrowser.setPlaylists([])
        if let galleryMode = viewMode.galleryMode {
            gallery.reload(rows: [], query: "", mode: galleryMode)
        }
        showResults()
        setConnectionMessage("")
        statusText = ""
        if currentSource == nil {
            updateConnectionButton()
        } else {
            updateConnectionButton()
        }
    }

    private func resetPlaylistBrowsing() {
        playlistListTask?.cancel()
        playlistEntryTask?.cancel()
        playlistListTask = nil
        playlistEntryTask = nil
        playlistGeneration += 1
        playlistEntryGeneration += 1
        playlistBrowser.setBusy(false)
        playlistBrowser.setConnectionAvailable(false)
        playlistBrowser.setPlaylists([])
    }

    private func loadPlaylists() {
        guard viewMode == .playlists else { return }
        playlistListTask?.cancel()
        playlistEntryTask?.cancel()
        playlistGeneration += 1
        playlistEntryGeneration += 1
        let generation = playlistGeneration
        guard let source = currentSource else {
            playlistBrowser.setPlaylists([])
            statusText = ""
            return
        }
        if Self.samplePreview {
            activeSourceID = source.id
            updateConnectionButton()
            playlistBrowser.setConnectionAvailable(true)
            statusText = "2 playlists · Select one to see its saved order."
            playlistBrowser.setPlaylists([
                .init(id: "sampleplaylist1", name: "e.lav"),
                .init(id: "sampleplaylist2", name: "Late Night")
            ], query: playlistQuery)
            if let id = pendingShortcut?.playlistID { playlistBrowser.restorePlaylist(id) }
            return
        }
        guard let userID = source.userID else {
            playlistBrowser.setPlaylists([])
            statusText = "Use Add Server to sign in to this server."
            return
        }
        let token = activeSourceID == source.id ? activeToken : nil
        playlistBrowser.setConnectionAvailable(token != nil)
        statusText = "Loading saved playlists…"
        let cache = playlistCache
        playlistListTask = Task { [weak self] in
            let cached = await cache.load(source: source, userID: userID)
            await MainActor.run {
                guard let self, self.playlistGeneration == generation,
                      self.currentSource?.id == source.id,
                      self.viewMode == .playlists else { return }
                if let cached {
                    self.statusText = token == nil
                        ? "Showing saved playlists · Connect to refresh and edit."
                        : "Showing saved playlists · Refreshing Jellyfin…"
                    self.playlistBrowser.setPlaylists(cached.playlists, query: self.playlistQuery)
                    if let id = self.pendingShortcut?.playlistID { self.playlistBrowser.restorePlaylist(id) }
                } else if token == nil {
                    self.statusText = "Click Connect to load playlists from this server."
                } else {
                    self.statusText = "Loading Jellyfin playlists…"
                }
            }
            guard let token, !Task.isCancelled else { return }
            do {
                let playlists = try await JellyfinClient(source: source).playlists(
                    userID: userID, token: token)
                await cache.savePlaylists(playlists, source: source, userID: userID)
                await MainActor.run {
                    guard let self, self.playlistGeneration == generation,
                          self.activeSourceID == source.id, self.viewMode == .playlists else { return }
                    self.playlistListTask = nil
                    self.statusText = playlists.isEmpty ? "No playlists found on this server." :
                        "\(playlists.count) playlists · Select one to see its saved order."
                    let previousID = self.playlistBrowser.selectedPlaylistID
                    self.playlistBrowser.setPlaylists(playlists, query: self.playlistQuery)
                    if let id = self.pendingShortcut?.playlistID { self.playlistBrowser.restorePlaylist(id); self.pendingShortcut = nil }
                    if self.playlistBrowser.selectedPlaylistID == previousID,
                       let selected = playlists.first(where: { $0.id == previousID }) {
                        self.loadPlaylistEntries(selected)
                    }
                }
            } catch {
                await MainActor.run {
                    guard let self, self.playlistGeneration == generation else { return }
                    self.playlistListTask = nil
                    self.statusText = cached == nil
                        ? "Could not load Jellyfin playlists. \(self.serverError(error))"
                        : "Showing saved playlists; refresh failed. \(self.serverError(error))"
                }
            }
        }
    }

    private func loadPlaylistEntries(_ playlist: JellyfinClient.ServerPlaylist) {
        playlistEntryTask?.cancel()
        playlistEntryGeneration += 1
        let generation = playlistEntryGeneration
        guard let source = currentSource else { return }
        if Self.samplePreview {
            let json = """
            {"Items":[
              {"Id":"sample001","PlaylistItemId":"entry001","Type":"Audio","Name":"First Light","Artists":["North Coast"],"Album":"Blue Hour","RunTimeTicks":2020000000},
              {"Id":"sample002","PlaylistItemId":"entry002","Type":"Audio","Name":"Waves at Dawn","Artists":["North Coast"],"Album":"Blue Hour","RunTimeTicks":2130000000},
              {"Id":"sample004","PlaylistItemId":"entry003","Type":"Audio","Name":"City Lights","Artists":["The Satellites"],"Album":"After Dark","RunTimeTicks":1860000000},
              {"Id":"sample005","PlaylistItemId":"entry004","Type":"Audio","Name":"Slow Orbit","Artists":["The Satellites"],"Album":"After Dark","RunTimeTicks":2260000000}
            ]}
            """
            struct PreviewPage: Decodable {
                let items: [JellyfinClient.PlaylistEntry]
                enum CodingKeys: String, CodingKey { case items = "Items" }
            }
            let entries = (try? JSONDecoder().decode(PreviewPage.self,
                from: Data(json.utf8)))?.items ?? []
            let subset = playlist.id == "sampleplaylist2" ? Array(entries.suffix(2)) : entries
            showPlaylistEntries(subset.map(JellyfinPlaylistCache.Entry.init),
                                playlist: playlist, source: source, cached: false)
            return
        }
        guard let userID = source.userID else { return }
        let token = activeSourceID == source.id ? activeToken : nil
        statusText = "Loading \(playlist.name)…"
        let cache = playlistCache
        playlistEntryTask = Task { [weak self] in
            let cached = await cache.load(source: source, userID: userID)?
                .entriesByPlaylistID[playlist.id]
            await MainActor.run {
                guard let self, self.playlistEntryGeneration == generation,
                      self.playlistBrowser.selectedPlaylistID == playlist.id,
                      self.currentSource?.id == source.id else { return }
                if let cached {
                    self.showPlaylistEntries(cached, playlist: playlist,
                                             source: source, cached: true)
                } else if token == nil {
                    self.statusText = "Click Connect to load \(playlist.name) from Jellyfin."
                }
            }
            guard let token, !Task.isCancelled else { return }
            do {
                let entries = try await JellyfinClient(source: source).playlistEntries(
                    playlistID: playlist.id, userID: userID, token: token)
                await cache.saveEntries(entries, playlistID: playlist.id,
                                                source: source, userID: userID)
                await MainActor.run {
                    guard let self, self.playlistEntryGeneration == generation,
                          self.playlistBrowser.selectedPlaylistID == playlist.id,
                          self.activeSourceID == source.id else { return }
                    self.playlistEntryTask = nil
                    self.showPlaylistEntries(entries.map(JellyfinPlaylistCache.Entry.init),
                                             playlist: playlist, source: source, cached: false)
                }
            } catch {
                await MainActor.run {
                    guard let self, self.playlistEntryGeneration == generation else { return }
                    self.playlistEntryTask = nil
                    self.playlistBrowser.setBusy(false)
                    self.statusText = cached == nil
                        ? "Could not load \(playlist.name). \(self.serverError(error))"
                        : "Showing saved order; refresh failed. \(self.serverError(error))"
                }
            }
        }
    }

    private func showPlaylistEntries(_ entries: [JellyfinPlaylistCache.Entry],
                                     playlist: JellyfinClient.ServerPlaylist,
                                     source: JellyfinSource, cached: Bool) {
        let rows = entries.compactMap { entry -> JellyfinPlaylistBrowserView.Track? in
            guard let row = Entry.item(entry.item).artworkRow(sourceID: source.id) else { return nil }
            return .init(entryID: entry.entryID, row: row,
                         playable: entry.item.kind?.lowercased() == "audio")
        }
        playlistBrowser.setTracks(rows, playlistName: playlist.name, source: source)
        playlistBrowser.setConnectionAvailable(!cached && activeSourceID == source.id && activeToken != nil)
        if !cached { playlistBrowser.setBusy(false) }
        statusText = cached
            ? "Showing saved order for \(playlist.name) · \(activeToken == nil ? "Connect to refresh and edit." : "Refreshing Jellyfin…")"
            : "\(rows.count) item\(rows.count == 1 ? "" : "s") in \(playlist.name) · Drag tracks to reorder."
    }

    private func movePlaylistEntry(_ entryID: String, to index: Int) {
        guard let source = currentSource, let token = activeToken,
              activeSourceID == source.id,
              let playlistID = playlistBrowser.selectedPlaylistID else { return }
        playlistBrowser.setBusy(true)
        statusText = "Saving playlist order…"
        Task { [weak self] in
            do {
                try await JellyfinClient(source: source).movePlaylistEntry(
                    playlistID: playlistID, entryID: entryID, to: index, token: token)
                await MainActor.run {
                    guard let self, self.activeSourceID == source.id,
                          self.playlistBrowser.selectedPlaylistID == playlistID else { return }
                    self.loadPlaylistEntries(.init(id: playlistID,
                        name: self.playlistName(for: playlistID)))
                }
            } catch {
                await MainActor.run {
                    guard let self else { return }
                    self.playlistBrowser.setBusy(false)
                    self.statusText = "Could not save playlist order. \(self.serverError(error))"
                }
            }
        }
    }

    private func removePlaylistEntries(_ entryIDs: [String]) {
        guard let source = currentSource, let token = activeToken,
              activeSourceID == source.id,
              let playlistID = playlistBrowser.selectedPlaylistID,
              let window = presentationWindow ?? window else { return }
        let alert = NSAlert()
        alert.messageText = "Remove \(entryIDs.count) item\(entryIDs.count == 1 ? "" : "s") from this playlist?"
        alert.informativeText = "This changes the playlist on \(source.displayName)."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self,
                  self.activeSourceID == source.id,
                  self.playlistBrowser.selectedPlaylistID == playlistID else { return }
            self.playlistBrowser.setBusy(true)
            self.statusText = "Removing playlist items…"
            Task { [weak self] in
                do {
                    try await JellyfinClient(source: source).removePlaylistEntries(
                        playlistID: playlistID, entryIDs: entryIDs, token: token)
                    await MainActor.run {
                        guard let self, self.activeSourceID == source.id,
                              self.playlistBrowser.selectedPlaylistID == playlistID else { return }
                        self.loadPlaylistEntries(.init(id: playlistID,
                            name: self.playlistName(for: playlistID)))
                    }
                } catch {
                    await MainActor.run {
                        guard let self else { return }
                        self.playlistBrowser.setBusy(false)
                        self.statusText = "Could not remove playlist items. \(self.serverError(error))"
                    }
                }
            }
        }
    }

    private func playlistName(for id: String) -> String {
        playlistBrowser.selectedPlaylistName ?? id
    }

    @objc func connectSelectedServer() {
        guard let source = currentSource else { return }
        if activeSourceID == source.id {
            sourceChanged()
            return
        }
        activeSourceID = nil
        activeToken = nil
        catalogTask?.cancel()
        requestTask?.cancel()
        resetPlaylistBrowsing()
        catalogTask = nil
        requestTask = nil
        catalogGeneration += 1
        requestGeneration += 1
        guard let userID = source.userID else {
            showDisconnectedStatus()
            if viewMode == .playlists { loadPlaylists() }
            updateConnectionButton()
            setConnectionMessage("Use Add Server to sign in to this server.")
            return
        }
        do {
            guard let token = try tokenLoader(source.id, userID) else {
                showDisconnectedStatus()
                if viewMode == .playlists { loadPlaylists() }
                updateConnectionButton()
                setConnectionMessage("Use Add Server to sign in to this server.")
                return
            }
            activeSourceID = source.id
            activeToken = token
            updateConnectionButton()
            setConnectionMessage("")
            if viewMode == .folders { loadLocation() }
            else if viewMode == .playlists { loadPlaylists() }
            else { loadCatalog(refreshCurrent: true) }
        } catch {
            showDisconnectedStatus()
            if viewMode == .playlists { loadPlaylists() }
            updateConnectionButton()
            setConnectionMessage("Could not access the saved token. Click Connect to try again.")
        }
    }

    @objc private func sourceChanged() {
        pendingShortcut = nil
        syncManagementPicker()
        onNavigationChanged?()
        activeSourceID = nil
        activeToken = nil
        locations = []
        searchField.stringValue = ""
        musicQuery = ""
        folderQuery = ""
        playlistQuery = ""
        catalogTask?.cancel()
        requestTask?.cancel()
        resetPlaylistBrowsing()
        catalogTask = nil
        requestTask = nil
        catalogGeneration += 1
        requestGeneration += 1
        catalogSourceID = nil
        catalogRefreshPolicy.reset()
        catalogItems = []
        catalogRows = []
        catalogByID = [:]
        musicLibraries = []
        catalogLibraryFailures = [:]
        selectedLibraryID = nil
        updateLibraryFilter()
        catalogIsLoading = false
        catalogIsRefreshing = false
        showDisconnectedStatus()
        if viewMode == .playlists { loadPlaylists() }
    }
    @objc private func viewChanged() {
        pendingShortcut = nil
        guard let newMode = ViewMode(rawValue: viewSelector.selectedSegment) else { return }
        table.deselectAll(nil)
        grid.deselectAll(nil)
        if viewMode == .folders {
            folderQuery = searchField.stringValue
            requestTask?.cancel()
            requestGeneration += 1
        } else if viewMode == .playlists {
            playlistQuery = searchField.stringValue
            resetPlaylistBrowsing()
        } else { musicQuery = searchField.stringValue }
        viewMode = newMode
        searchField.stringValue = viewMode == .folders ? folderQuery :
            (viewMode == .playlists ? playlistQuery : musicQuery)
        updateModeVisibility()
        if viewMode == .folders { loadLocation() }
        else if viewMode == .playlists { loadPlaylists() }
        else { loadCatalog() }
    }
    @objc private func connectServer() { onConnect() }

    @objc private func manageServer() { onManageServer?() }

    @objc private func playItemByID() {
        guard let source = currentSource else { return }
        onPlayItem(source)
    }
    @objc private func signOutSelectedServer() {
        guard let source = currentSource else { return }
        onSignOut(source)
    }
    @objc private func goBack() {
        guard !locations.isEmpty else { return }
        locations.removeLast()
        searchField.stringValue = ""
        loadLocation()
    }
    @objc private func openClickedCard(_ recognizer: NSClickGestureRecognizer) {
        let point = recognizer.location(in: grid)
        guard let index = grid.indexPathForItem(at: point)?.item, containers.indices.contains(index) else { return }
        openContainer(containers[index])
    }
    @objc private func openSelected() {
        guard let index = grid.selectionIndexPaths.first?.item, containers.indices.contains(index) else { return }
        openContainer(containers[index])
    }
    private func openContainer(_ entry: Entry) {
        locations.append(Location(id: entry.id, name: entry.name))
        searchField.stringValue = ""
        loadLocation()
    }
    @objc private func searchSubmitted() {
        if viewMode == .folders { loadLocation() }
        else if viewMode == .playlists { playlistBrowser.filter(searchField.stringValue) }
        else { filterCatalog() }
    }
    func controlTextDidChange(_ obj: Notification) {
        pendingShortcut = nil
        if viewMode == .folders { folderQuery = searchField.stringValue; loadLocation(debounce: true) }
        else if viewMode == .playlists {
            playlistQuery = searchField.stringValue
            playlistBrowser.filter(playlistQuery)
        }
        else { musicQuery = searchField.stringValue; filterCatalog() }
    }

    private func loadLocation(debounce: Bool = false) {
        guard viewMode == .folders else { return }
        requestTask?.cancel()
        requestGeneration += 1
        let generation = requestGeneration
        containers = []
        songs = []
        showResults()
        backButton.isEnabled = !locations.isEmpty
        locationLabel.stringValue = locations.last?.name ?? "Music Libraries"
        searchField.placeholderString = locations.isEmpty ? "Search all music libraries" :
            "Search this location and subfolders"
        guard let source = currentSource else {
            updateConnectionButton()
            statusText = ""
            return
        }
        guard let userID = source.userID,
              activeSourceID == source.id, let token = activeToken else {
            showDisconnectedStatus()
            return
        }
        let parentID = locations.last?.id
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        statusText = query.isEmpty ? "Loading…" : "Searching this location and subfolders…"
        requestTask = Task { [weak self] in
            if debounce { try? await Task.sleep(nanoseconds: 300_000_000) }
            guard !Task.isCancelled else { return }
            do {
                let client = JellyfinClient(source: source)
                let found: [Entry]
                if !query.isEmpty {
                    if let parentID {
                        found = try await client.searchMusic(query, userID: userID,
                            token: token, parentID: parentID).map(Entry.item)
                    } else {
                        let libraries = try await client.musicLibraries(userID: userID, token: token)
                        var matches = libraries.filter { $0.name.localizedCaseInsensitiveContains(query) }.map(Entry.library)
                        for library in libraries {
                            try Task.checkCancellation()
                            matches += try await client.searchMusic(query, userID: userID,
                                token: token, parentID: library.id).map(Entry.item)
                        }
                        var seen = Set<String>()
                        found = matches.filter { seen.insert($0.id).inserted }
                    }
                } else if let parentID {
                    found = try await client.browseChildren(parentID: parentID,
                        userID: userID, token: token).map(Entry.item)
                } else {
                    found = try await client.musicLibraries(userID: userID,
                        token: token).map(Entry.library)
                }
                await MainActor.run {
                    guard let self, self.requestGeneration == generation else { return }
                    self.updateConnectionButton()
                    self.setConnectionMessage("")
                    self.containers = found.filter(\.isContainer).sorted {
                        if $0.browseRank != $1.browseRank { return $0.browseRank < $1.browseRank }
                        return $0.name.localizedStandardCompare($1.name) == .orderedAscending
                    }
                    self.songs = self.sortedEntries(found.filter { !$0.isContainer })
                    self.showResults()
                    let songKind = query.isEmpty ? "loose track" : "matching song"
                    let songCount = self.songs.count
                    self.statusText = found.isEmpty ? "Nothing found here." :
                        "\(self.containers.count) collections · \(songCount) \(songKind)\(songCount == 1 ? "" : "s") · Open to browse, select to add."
                    if let next = self.previewPath.first,
                       let match = self.containers.first(where: { $0.name == next }) {
                        self.previewPath.removeFirst()
                        self.openContainer(match)
                    } else if self.previewPath.isEmpty, self.previewDepth > 0,
                              let first = self.containers.first {
                        self.previewDepth -= 1
                        self.openContainer(first)
                    }
                }
            } catch {
                let reason: String
                switch error {
                case JellyfinError.httpStatus(let code): reason = "HTTP \(code)"
                case JellyfinError.network: reason = "network"
                case JellyfinError.invalidResponse: reason = "invalid response"
                default: reason = "unexpected response"
                }
                AppLog.write("jellyfin", "Browse failed: \(reason)")
                await MainActor.run {
                    guard let self, self.requestGeneration == generation else { return }
                    self.updateConnectionButton()
                    self.setConnectionMessage("Could not load this location (\(reason)).")
                    self.statusText = ""
                }
            }
        }
    }

    private func selectedEntries() -> [Entry] {
        if viewMode.galleryMode != nil { return [] }
        let cards = viewMode == .folders ? grid.selectionIndexPaths.compactMap { index in
            containers.indices.contains(index.item) ? containers[index.item] : nil
        } : []
        let tracks = table.selectedRowIndexes.compactMap { index in
            songs.indices.contains(index) ? songs[index] : nil
        }
        return cards + tracks
    }
    private var selectedTableRows: [LibraryRow] {
        guard let sourceID = currentSource?.id else { return [] }
        return table.selectedRowIndexes.compactMap { index in
            songs.indices.contains(index) ? songs[index].artworkRow(sourceID: sourceID) : nil
        }
    }
    private var contextTableRows: [LibraryRow] {
        let clicked = table.clickedRow
        guard songs.indices.contains(clicked), let sourceID = currentSource?.id else {
            return selectedTableRows
        }
        if table.selectedRowIndexes.contains(clicked) { return selectedTableRows }
        return songs[clicked].artworkRow(sourceID: sourceID).map { [$0] } ?? []
    }

    private var relatedAlbumRows: [LibraryRow] {
        guard let selected = contextTableRows.first else { return [] }
        return RemoteTrackSort.albumRows(for: selected, in: relatedCatalogRows)
    }

    private var relatedArtistRows: [LibraryRow] {
        guard let selected = contextTableRows.first else { return [] }
        return RemoteTrackSort.artistRows(for: selected, in: relatedCatalogRows)
    }

    private var relatedCatalogRows: [LibraryRow] {
        guard let sourceID = currentSource?.id, catalogSourceID == sourceID else { return [] }
        guard let selectedLibraryID else { return catalogRows }
        return catalogRows.filter { row in
            guard case .jellyfin(_, let itemID) = row.remoteReference else { return false }
            return catalogByID[itemID]?.glowBobbinLibraryID == selectedLibraryID
        }
    }

    private func updateSelection() {
        let albumDetail = viewMode == .albums && gallery.isShowingAlbumDetail
        resultsActionsConstraint.isActive = !albumDetail
        resultsCompactConstraint.isActive = albumDetail
        addButton.title = viewMode == .songs ? "Save Selected Songs to My Library" :
            (viewMode == .albums ? "Save Selected Album to My Library" : "Save to My Library")
        queueButton.isHidden = albumDetail
        addButton.isHidden = albumDetail
        if viewMode == .playlists {
            openButton.isEnabled = false
            queueButton.isEnabled = false
            addButton.isEnabled = false
            return
        }
        openButton.isEnabled = grid.selectionIndexPaths.count == 1
        let galleryRows = viewMode.galleryMode == nil ? [] : gallery.selectedRows
        let tableSelected = viewMode.galleryMode == nil && !table.selectedRowIndexes.isEmpty
        queueButton.isEnabled = tableSelected || !galleryRows.isEmpty
        addButton.isEnabled = !isAdding && (!selectedEntries().isEmpty || !galleryRows.isEmpty)
    }

    @objc private func playClickedTrack() {
        playRows(contextTableRows)
    }

    @objc private func queueSelected() {
        if viewMode.galleryMode != nil {
            queueRows(gallery.selectedRows)
            return
        }
        queueRows(selectedTableRows)
    }

    private func playRows(_ rows: [LibraryRow]) {
        guard !rows.isEmpty else { return }
        onPlay(rows)
        statusText = "Playing \(rows.count) track\(rows.count == 1 ? "" : "s") in GlowBobbin; not saved to your Library."
    }

    private func playRowsNext(_ rows: [LibraryRow]) {
        guard !rows.isEmpty else { return }
        onPlayNext(rows)
        statusText = "Queued \(rows.count) track\(rows.count == 1 ? "" : "s") to play next; not saved to your Library."
    }

    private func queueRows(_ rows: [LibraryRow]) {
        guard !rows.isEmpty else { return }
        onQueue(rows)
        statusText = "Added \(rows.count) track\(rows.count == 1 ? "" : "s") to the playlist; not saved to your Library."
    }

    @objc private func contextPlayNow() { playRows(contextTableRows) }
    @objc private func contextPlayNext() { playRowsNext(contextTableRows) }
    @objc private func contextQueue() { queueRows(contextTableRows) }
    private func downloadRows(_ rows: [LibraryRow]) {
        guard let source = currentSource else { return }
        let items = rows.compactMap { row -> JellyfinClient.CatalogItem? in
            guard case .jellyfin(_, let id) = row.remoteReference else { return nil }
            return catalogByID[id]
        }
        guard !items.isEmpty, database.saveRemoteItems(sourceID: source.id, items: items) else {
            statusText = "Could not save this music before downloading."
            return
        }
        onAdded(source.id)
        onDownload?(rows)
    }
    @objc private func contextDownload() { downloadRows(contextTableRows) }
    @objc private func contextRemoveDownload() { onRemoveDownload?(contextTableRows) }

    @objc private func contextSave() { saveRows(contextTableRows) }
    @objc private func contextPlayAlbum() { playRows(relatedAlbumRows) }
    @objc private func contextPlayArtist() { playRows(relatedArtistRows) }
    @objc private func contextQueueAlbum() { queueRows(relatedAlbumRows) }
    @objc private func contextAddToServerPlaylist() { addToServerPlaylist(rows: contextTableRows) }
    @objc private func contextAddAlbumToServerPlaylist() { addToServerPlaylist(rows: relatedAlbumRows) }
    @objc private func contextAddArtistToServerPlaylist() { addToServerPlaylist(rows: relatedArtistRows) }
    @objc private func contextAddCardsToServerPlaylist() {
        addToServerPlaylist(entries: selectedEntries().filter(\.isContainer))
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.menu === sourcePicker.menu || menuItem.menu === libraryFilter.menu {
            return true
        }
        switch menuItem.action {
        case #selector(contextDownload):
            let state = downloadState?(contextTableRows) ?? ""
            menuItem.title = state == "Downloaded" ? "Downloaded" : state == "Downloading…" ? state : "Download"
            return state == "Download"
        case #selector(contextRemoveDownload):
            let state = downloadState?(contextTableRows) ?? ""
            menuItem.title = state == "Downloading…" ? "Cancel Download" : "Remove Download"
            return state == "Downloading…" || contextTableRows.contains { $0.remoteReference.flatMap { JellyfinDownloads.shared.localURL(for: $0) } != nil }
        case #selector(connectSelectedServer), #selector(playItemByID): return currentSource != nil
        case #selector(manageServer): return onManageServer != nil
        case #selector(contextPlayAlbum), #selector(contextQueueAlbum),
             #selector(contextAddAlbumToServerPlaylist): return !isAdding && !relatedAlbumRows.isEmpty
        case #selector(contextPlayArtist), #selector(contextAddArtistToServerPlaylist):
            return !isAdding && !relatedArtistRows.isEmpty
        case #selector(contextAddCardsToServerPlaylist):
            return !isAdding && !selectedEntries().filter(\.isContainer).isEmpty
        case #selector(contextAddToServerPlaylist): return !isAdding && !contextTableRows.isEmpty
        case #selector(contextSave): return !isAdding && !contextTableRows.isEmpty
        default: return !contextTableRows.isEmpty
        }
    }

    private func addToServerPlaylist(rows: [LibraryRow] = [], entries: [Entry] = []) {
        guard !isAdding, let source = currentSource, let userID = source.userID,
              activeSourceID == source.id, let token = activeToken else {
            statusText = "Click Connect to edit a Jellyfin playlist."
            return
        }
        var seen = Set<String>()
        let rowIDs = rows.compactMap { row -> String? in
            guard case .jellyfin(let sourceID, let itemID) = row.remoteReference,
                  sourceID == source.id, seen.insert(itemID).inserted else { return nil }
            return itemID
        }
        guard !rowIDs.isEmpty || !entries.isEmpty else { return }
        isAdding = true
        updateSelection()
        statusText = "Loading Jellyfin playlists…"
        Task { [weak self] in
            do {
                let client = JellyfinClient(source: source)
                async let playlists = client.playlists(userID: userID, token: token)
                var ids = rowIDs
                for entry in entries {
                    if entry.isContainer {
                        ids += try await client.audioCatalog(libraryID: entry.id,
                                                              userID: userID, token: token).map(\.id)
                    } else { ids.append(entry.id) }
                }
                var unique = Set<String>()
                ids = ids.filter { unique.insert($0).inserted }
                let choices = try await playlists
                await MainActor.run {
                    guard let self else { return }
                    guard self.activeSourceID == source.id else {
                        self.isAdding = false
                        self.updateSelection()
                        return
                    }
                    guard !ids.isEmpty else {
                        self.isAdding = false
                        self.updateSelection()
                        self.statusText = "No songs found in the selection."
                        return
                    }
                    guard !choices.isEmpty else {
                        self.isAdding = false
                        self.updateSelection()
                        self.statusText = "No Jellyfin playlists found for this account."
                        return
                    }
                    self.chooseServerPlaylist(choices, itemIDs: ids,
                                              source: source, userID: userID, token: token)
                }
            } catch {
                await MainActor.run {
                    guard let self else { return }
                    self.isAdding = false
                    self.updateSelection()
                    self.statusText = "Could not load music or playlists from Jellyfin. \(self.serverError(error))"
                }
            }
        }
    }

    private func chooseServerPlaylist(_ choices: [JellyfinClient.ServerPlaylist], itemIDs: [String],
                                      source: JellyfinSource, userID: String, token: String) {
        guard let window = presentationWindow ?? window else { return }
        let picker = NSPopUpButton()
        picker.addItems(withTitles: choices.map(\.name))
        picker.frame = NSRect(x: 0, y: 0, width: 300, height: 28)
        let alert = NSAlert()
        alert.messageText = "Add \(itemIDs.count) song\(itemIDs.count == 1 ? "" : "s") to Jellyfin playlist"
        alert.informativeText = "Choose a playlist on \(source.displayName)."
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        alert.accessoryView = picker
        statusText = ""
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            guard response == .alertFirstButtonReturn,
                  choices.indices.contains(picker.indexOfSelectedItem),
                  self.activeSourceID == source.id else {
                self.isAdding = false
                self.updateSelection()
                return
            }
            let playlist = choices[picker.indexOfSelectedItem]
            self.statusText = "Adding songs to \(playlist.name)…"
            Task { [weak self] in
                do {
                    try await JellyfinClient(source: source).addToPlaylist(
                        playlistID: playlist.id, itemIDs: itemIDs,
                        userID: userID, token: token)
                    await MainActor.run {
                        guard let self else { return }
                        self.isAdding = false
                        self.updateSelection()
                        self.statusText = "Added \(itemIDs.count) song\(itemIDs.count == 1 ? "" : "s") to Jellyfin playlist \(playlist.name)."
                    }
                } catch {
                    await MainActor.run {
                        guard let self else { return }
                        self.isAdding = false
                        self.updateSelection()
                        self.statusText = "Could not add songs to \(playlist.name). \(self.serverError(error))"
                    }
                }
            }
        }
    }

    private func serverError(_ error: Error) -> String {
        switch error {
        case JellyfinError.httpStatus(let code): return "Jellyfin returned HTTP \(code)."
        case JellyfinError.network: return "The server connection failed."
        default: return "Jellyfin sent an unexpected response."
        }
    }

    private func saveRows(_ rows: [LibraryRow]) {
        guard !isAdding, let sourceID = currentSource?.id else { return }
        var seen = Set<String>()
        let items = rows.compactMap { row -> JellyfinClient.CatalogItem? in
            guard case .jellyfin(_, let itemID) = row.remoteReference,
                  seen.insert(itemID).inserted else { return nil }
            return catalogByID[itemID]
        }
        guard !items.isEmpty else { return }
        isAdding = true
        updateSelection()
        statusText = "Adding music to GlowBobbin Library…"
        Task { [weak self] in
            let saved = self?.database.saveRemoteItems(sourceID: sourceID, items: items) ?? false
            await MainActor.run {
                guard let self else { return }
                self.isAdding = false
                self.updateSelection()
                if saved {
                    self.statusText = "Added \(items.count) song\(items.count == 1 ? "" : "s") to GlowBobbin Library."
                    self.gallery.refreshActions()
                    self.onAdded(sourceID)
                } else {
                    self.statusText = "Could not save the selected music."
                }
            }
        }
    }

    @objc private func addSelected() {
        if viewMode.galleryMode != nil {
            saveRows(gallery.selectedRows)
            return
        }
        if viewMode == .songs {
            saveRows(selectedTableRows)
            return
        }
        guard !isAdding else { return }
        guard let source = currentSource, let userID = source.userID,
              activeSourceID == source.id, let token = activeToken else {
            statusText = "Click Connect to add music from this server."
            return
        }
        let selected = selectedEntries()
        guard !selected.isEmpty else { return }
        isAdding = true
        updateSelection()
        statusText = "Adding music to GlowBobbin Library…"
        Task { [weak self] in
            do {
                let client = JellyfinClient(source: source)
                var items: [JellyfinClient.CatalogItem] = []
                for entry in selected {
                    if entry.isContainer {
                        items.append(contentsOf: try await client.audioCatalog(
                            libraryID: entry.id, userID: userID, token: token))
                    } else if let item = entry.item {
                        items.append(item)
                    }
                }
                let unique = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                let saved = self?.database.saveRemoteItems(sourceID: source.id,
                    items: Array(unique.values)) ?? false
                await MainActor.run {
                    guard let self else { return }
                    self.isAdding = false
                    self.updateSelection()
                    if saved {
                        self.statusText = "Added \(unique.count) song\(unique.count == 1 ? "" : "s") to GlowBobbin Library."
                        self.onAdded(source.id)
                    } else {
                        self.statusText = "Could not save the selected music."
                    }
                }
            } catch {
                await MainActor.run {
                    guard let self else { return }
                    self.isAdding = false
                    self.updateSelection()
                    let reason: String
                    switch error {
                    case JellyfinError.httpStatus(let code): reason = "Jellyfin returned HTTP \(code)."
                    case JellyfinError.network: reason = "The server connection failed."
                    default: reason = "Jellyfin sent an unexpected response."
                    }
                    self.statusText = "Could not add music. \(reason)"
                }
            }
        }
    }

    func numberOfSections(in collectionView: NSCollectionView) -> Int { 1 }
    func collectionView(_ collectionView: NSCollectionView,
                        numberOfItemsInSection section: Int) -> Int { containers.count }
    func collectionView(_ collectionView: NSCollectionView,
                        itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let card = collectionView.makeItem(withIdentifier: JellyfinRemoteCard.reuseID,
                                           for: indexPath) as! JellyfinRemoteCard
        if containers.indices.contains(indexPath.item) {
            card.configure(containers[indexPath.item], sourceID: currentSource?.id, artwork: artwork)
        }
        return card
    }
    func collectionView(_ collectionView: NSCollectionView,
                        didSelectItemsAt indexPaths: Set<IndexPath>) { updateSelection() }
    func collectionView(_ collectionView: NSCollectionView,
                        didDeselectItemsAt indexPaths: Set<IndexPath>) { updateSelection() }
    func numberOfRows(in tableView: NSTableView) -> Int { songs.count }
    func tableViewSelectionDidChange(_ notification: Notification) { updateSelection() }
    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
        guard tableView === table, let descriptor = table.sortDescriptors.first,
              let key = descriptor.key else { return }
        sortColumnID = key
        sortAscending = descriptor.ascending
        let selectedIDs = Set(table.selectedRowIndexes.compactMap { index in
            songs.indices.contains(index) ? songs[index].id : nil
        })
        songs = sortedEntries(songs)
        table.reloadData()
        let selectedIndexes = IndexSet(songs.indices.filter { selectedIDs.contains(songs[$0].id) })
        table.selectRowIndexes(selectedIndexes, byExtendingSelection: false)
    }

    private func sortedEntries(_ entries: [Entry]) -> [Entry] {
        guard let sourceID = currentSource?.id else { return entries }
        let keyed = entries.map { (entry: $0, row: $0.artworkRow(sourceID: sourceID)) }
        return keyed.sorted { lhs, rhs in
            guard let a = lhs.row, let b = rhs.row else {
                return lhs.entry.name.localizedStandardCompare(rhs.entry.name) == .orderedAscending
            }
            return RemoteTrackSort.precedes(a, b, columnID: sortColumnID,
                                            ascending: sortAscending)
        }.map(\.entry)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard songs.indices.contains(row), let id = tableColumn?.identifier.rawValue,
              let sourceID = currentSource?.id,
              let item = songs[row].artworkRow(sourceID: sourceID) else { return nil }
        return LibraryTrackTable.cell(for: item, columnID: id, in: tableView,
            owner: self, sourceNames: [sourceID: currentSource?.displayName ?? "Jellyfin"],
            artwork: artwork)
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard songs.indices.contains(row), let sourceID = currentSource?.id,
              let item = songs[row].artworkRow(sourceID: sourceID) else { return nil }
        return LibraryDraggedTrack(row: item).pasteboardItem()
    }
}

private final class JellyfinRemoteCard: NSCollectionViewItem {
    static let reuseID = NSUserInterfaceItemIdentifier("JellyfinRemoteCard")
    private let cover = SquareArtworkView(cornerRadius: 7, alignTop: true)
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private var representedID = ""

    override var isSelected: Bool {
        didSet {
            view.layer?.backgroundColor = isSelected ? NSColor.selectedContentBackgroundColor.withAlphaComponent(0.20).cgColor : NSColor.clear.cgColor
            titleLabel.textColor = isSelected ? .selectedContentBackgroundColor : .labelColor
        }
    }
    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        root.layer?.cornerRadius = 9
        cover.imageScaling = .scaleProportionallyDown
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        detailLabel.font = .systemFont(ofSize: 11)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.lineBreakMode = .byTruncatingTail
        for child in [cover, titleLabel, detailLabel] {
            child.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(child)
        }
        NSLayoutConstraint.activate([
            cover.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 5),
            cover.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -5),
            cover.topAnchor.constraint(equalTo: root.topAnchor, constant: 5),
            cover.heightAnchor.constraint(equalTo: cover.widthAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: cover.leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: cover.trailingAnchor),
            titleLabel.topAnchor.constraint(equalTo: cover.bottomAnchor, constant: 7),
            detailLabel.leadingAnchor.constraint(equalTo: cover.leadingAnchor),
            detailLabel.trailingAnchor.constraint(equalTo: cover.trailingAnchor),
            detailLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2)
        ])
        view = root
    }

    func configure(_ entry: JellyfinRemoteBrowserWindowController.Entry, sourceID: UUID?,
                   artwork: LibraryArtworkResolver) {
        representedID = entry.id
        titleLabel.stringValue = entry.name
        detailLabel.stringValue = entry.detail
        let symbol: String
        switch entry.detail {
        case "Music library": symbol = "music.note.list"
        case "Artist": symbol = "music.mic"
        case "Folder": symbol = "folder.fill"
        default: symbol = "square.stack"
        }
        cover.image = NSImage(systemSymbolName: symbol, accessibilityDescription: entry.detail)?
            .withSymbolConfiguration(.init(pointSize: 42, weight: .regular))
        cover.imageScaling = .scaleProportionallyDown
        guard let sourceID, let row = entry.artworkRow(sourceID: sourceID) else { return }
        let key = entry.id
        let box = RemoteCardWeakBox(self)
        Task.detached(priority: .utility) {
            guard let image = await artwork.thumbnail(for: row, maxPixel: 360) else { return }
            await MainActor.run {
                guard let card = box.value, card.representedID == key else { return }
                card.cover.image = image
                card.cover.imageScaling = .scaleProportionallyUpOrDown
            }
        }
    }
}

private final class RemoteCardWeakBox<T: AnyObject>: @unchecked Sendable {
    weak var value: T?
    init(_ value: T?) { self.value = value }
}
