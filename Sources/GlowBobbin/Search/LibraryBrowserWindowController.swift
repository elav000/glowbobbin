import AppKit

/// Sortable, filterable Library browser window.
/// Replaces `SearchWindowController` with a full table backed by `LibraryDatabase`.
final class LibraryBrowserWindowController: NSWindowController,
    NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSMenuItemValidation {

    var onDownload: (([LibraryRow]) -> Void)?
    var onRemoveDownload: (([LibraryRow]) -> Void)?
    var downloadState: (([LibraryRow]) -> String)?
    func refreshDownloads() {
        gallery.refreshActions()
        tableView.reloadData()
    }

    private let database: LibraryDatabase
    private let browseLoader: LibraryBrowseLoader
    private let scanner: LibraryScanner
    private var colors: PlaylistColors
    private let onAdd: ([LibraryRow], Bool) -> Void
    private let onPlayNext: ([LibraryRow]) -> Void
    private let onManageFolders: () -> Void
    private let onViewRemoteServers: () -> Void

    // Table data
    private var rows: [LibraryRow] = []
    private var reloadTask: Task<Void, Never>?
    private var reloadGeneration = 0
    private var pendingArtistName: String?
    private var pendingAlbumArtist: String?
    private var pendingAlbumName: String?
    private var currentSort: SortColumn = .title
    private var ascending: Bool = true
    private var filterText: String = ""
    private var sourceNames: [UUID: String] = [:]
    private var selectedSourceID: UUID?
    var activeJellyfinSourceID: UUID? { selectedSourceID }
    private var localOnly = false
    private let artwork = ArtworkProvider()
    private lazy var rowArtwork = LibraryArtworkResolver(local: artwork)

    // UI
    private let searchField = NSSearchField()
    private let headingLabel = NSTextField(labelWithString: "Songs")
    private let countLabel = NSTextField(labelWithString: "")
    private let sourcePicker = NSPopUpButton()
    private let optionsButton = NSPopUpButton()
    private let addBtn = NSButton(title: "Add to Playlist", target: nil, action: nil)
    private let addPlayBtn = NSButton(title: "Play", target: nil, action: nil)
    private let jellyfinSetupBanner = NSView()
    private let jellyfinSetupLabel = NSTextField(labelWithString: "")
    private let jellyfinSetupButton = NSButton(title: "Browse Server…", target: nil, action: nil)
    private var jellyfinSetupHeight: NSLayoutConstraint?
    private let viewSelector = NSSegmentedControl(labels: ["Songs", "Artists", "Albums"],
                                                  trackingMode: .selectOne, target: nil, action: nil)
    private let gallery = LibraryGalleryView(frame: .zero)
    var onNavigationChanged: (() -> Void)?
    var navigationCategory: Int { viewMode.rawValue }
    var sidebarFilter: NSPopUpButton { sourcePicker }
    func useSidebarNavigation() {
        viewSelector.isHidden = true
        viewSelector.widthAnchor.constraint(equalToConstant: 0).isActive = true
        viewSelector.heightAnchor.constraint(equalToConstant: 0).isActive = true
    }
    private var viewMode: LibraryViewMode = .songs
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let progressLabel = NSTextField(labelWithString: "Ready")
    private let cancelScanButton = NSButton(title: "Cancel Scan", target: nil, action: nil)
    private let scanSpinner = NSProgressIndicator()
    private var scanNeedsReload = false
    private var scanIsActive = false
    private let emptyOverlay = NSView()
    private let emptyLabel = NSTextField(wrappingLabelWithString:
        "Add a folder to build your library.")
    private let emptyButton = NSButton(title: "Manage Folders\u{2026}",
                                       target: nil, action: nil)

    // Coarse reload timer
    private var reloadTimer: Timer?
    private let numberFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f
    }()

    // MARK: - Init

    init(database: LibraryDatabase,
         scanner: LibraryScanner,
         colors: PlaylistColors,
         onAdd: @escaping ([LibraryRow], Bool) -> Void,
         onPlayNext: @escaping ([LibraryRow]) -> Void,
         onManageFolders: @escaping () -> Void,
         onViewRemoteServers: @escaping () -> Void = {}) {
        self.database = database
        self.browseLoader = LibraryBrowseLoader(database: database)
        self.scanner = scanner
        self.colors = colors
        self.onAdd = onAdd
        self.onPlayNext = onPlayNext
        self.onManageFolders = onManageFolders
        self.onViewRemoteServers = onViewRemoteServers

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 850, height: 560),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered, defer: false)
        window.title = "Library"
        window.contentMinSize = NSSize(width: 700, height: 400)
        window.center()
        // Remember size and position across launches. AppKit persists the frame
        // itself; center() above only applies the first time, before any saved
        // frame exists.
        window.setFrameAutosaveName("GlowBobbinLibraryWindow")
        super.init(window: window)

        buildLayout()
        applyColors(colors)
        wireScanner()
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { reloadTimer?.invalidate(); reloadTask?.cancel() }

    // MARK: - Layout

    private func buildLayout() {
        guard let content = window?.contentView else { return }
        NSLayoutConstraint.activate([
            content.widthAnchor.constraint(greaterThanOrEqualToConstant: 700),
            content.heightAnchor.constraint(greaterThanOrEqualToConstant: 400)
        ])

        headingLabel.font = .systemFont(ofSize: 27, weight: .bold)
        headingLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.font = .systemFont(ofSize: 12)
        countLabel.textColor = .secondaryLabelColor
        countLabel.translatesAutoresizingMaskIntoConstraints = false

        // The top row follows the native Music library: a clear section title,
        // search on the right, and browsing controls below it.
        searchField.placeholderString = "Search Library"
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false
        viewSelector.selectedSegment = 0
        viewSelector.target = self
        viewSelector.action = #selector(viewChanged)
        viewSelector.translatesAutoresizingMaskIntoConstraints = false
        sourcePicker.target = self
        sourcePicker.action = #selector(sourceChanged)
        sourcePicker.translatesAutoresizingMaskIntoConstraints = false
        sourcePicker.setContentHuggingPriority(.required, for: .horizontal)
        jellyfinSetupBanner.translatesAutoresizingMaskIntoConstraints = false
        jellyfinSetupBanner.wantsLayer = true
        jellyfinSetupBanner.layer?.cornerRadius = 8
        jellyfinSetupBanner.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor
        jellyfinSetupLabel.font = .systemFont(ofSize: 12, weight: .medium)
        jellyfinSetupLabel.lineBreakMode = .byTruncatingTail
        jellyfinSetupLabel.translatesAutoresizingMaskIntoConstraints = false
        jellyfinSetupButton.target = self
        jellyfinSetupButton.action = #selector(viewRemoteServersTapped)
        jellyfinSetupButton.translatesAutoresizingMaskIntoConstraints = false
        jellyfinSetupBanner.addSubview(jellyfinSetupLabel)
        jellyfinSetupBanner.addSubview(jellyfinSetupButton)
        jellyfinSetupHeight = jellyfinSetupBanner.heightAnchor.constraint(equalToConstant: 0)
        jellyfinSetupHeight?.isActive = true
        jellyfinSetupBanner.isHidden = true
        optionsButton.target = self
        optionsButton.action = #selector(optionsChanged)
        optionsButton.translatesAutoresizingMaskIntoConstraints = false
        optionsButton.setContentHuggingPriority(.required, for: .horizontal)
        gallery.onDownload = { [weak self] rows in self?.downloadRows(rows) }
        gallery.onRemoveDownload = { [weak self] rows in self?.onRemoveDownload?(rows) }
        gallery.downloadState = { [weak self] rows in self?.downloadState?(rows) ?? "" }
        gallery.onAdd = { [weak self] rows, play in self?.onAdd(rows, play) }
        gallery.onRemove = { [weak self] rows in self?.removeFromLibrary(rows) }
        gallery.onPlayNext = { [weak self] rows in self?.onPlayNext(rows) }
        gallery.onSelection = { [weak self] in self?.updateFooterActions() }
        gallery.translatesAutoresizingMaskIntoConstraints = false
        gallery.isHidden = true

        // Progress label
        progressLabel.font = NSFont.systemFont(ofSize: 11)
        progressLabel.textColor = .secondaryLabelColor
        progressLabel.alignment = .right
        progressLabel.lineBreakMode = .byTruncatingHead
        progressLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        progressLabel.translatesAutoresizingMaskIntoConstraints = false

        cancelScanButton.target = self
        cancelScanButton.action = #selector(cancelScanTapped)
        cancelScanButton.translatesAutoresizingMaskIntoConstraints = false
        cancelScanButton.isHidden = true
        scanSpinner.style = .spinning
        scanSpinner.controlSize = .small
        scanSpinner.isDisplayedWhenStopped = false
        scanSpinner.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(cancelScanButton)
        content.addSubview(scanSpinner)

        // Buttons
        addBtn.target = self
        addBtn.action = #selector(addSelected)
        addBtn.translatesAutoresizingMaskIntoConstraints = false
        addPlayBtn.target = self
        addPlayBtn.action = #selector(addAndPlaySelected)
        addPlayBtn.translatesAutoresizingMaskIntoConstraints = false
        buildOptionsMenu()

        LibraryTrackTable.configure(tableView)

        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(addSelected)
        tableView.menu = makeContextMenu()
        // Column order, widths and visibility persist; the header's context
        // menu toggles columns and dragging a header reorders them.
        tableView.autosaveName = "GlowBobbinLibraryColumns"
        tableView.autosaveTableColumns = true
        tableView.allowsColumnReordering = true
        tableView.allowsColumnResizing = true
        tableView.headerView?.menu = makeColumnMenu()
        // Drag OUT: publish each dragged row's file URL so it can be dropped on
        // the playlist window (which accepts file-URL drops).
        tableView.setDraggingSourceOperationMask(.copy, forLocal: true)
        tableView.setDraggingSourceOperationMask(.copy, forLocal: false)

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        // Empty overlay
        emptyOverlay.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyButton.target = self
        emptyButton.action = #selector(manageFoldersTapped)
        emptyButton.translatesAutoresizingMaskIntoConstraints = false
        emptyOverlay.addSubview(emptyLabel)
        emptyOverlay.addSubview(emptyButton)
        NSLayoutConstraint.activate([
            emptyLabel.centerXAnchor.constraint(equalTo: emptyOverlay.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: emptyOverlay.centerYAnchor, constant: -20),
            emptyLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 300),
            emptyButton.centerXAnchor.constraint(equalTo: emptyOverlay.centerXAnchor),
            emptyButton.topAnchor.constraint(equalTo: emptyLabel.bottomAnchor, constant: 10),
        ])

        content.addSubview(searchField)
        content.addSubview(headingLabel)
        content.addSubview(countLabel)
        content.addSubview(viewSelector)
        content.addSubview(sourcePicker)
        content.addSubview(jellyfinSetupBanner)
        content.addSubview(optionsButton)
        content.addSubview(progressLabel)
        content.addSubview(scrollView)
        content.addSubview(gallery)
        content.addSubview(emptyOverlay)
        content.addSubview(addBtn)
        content.addSubview(addPlayBtn)

        NSLayoutConstraint.activate([
            // Top bar
            headingLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            headingLabel.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            countLabel.leadingAnchor.constraint(equalTo: headingLabel.leadingAnchor),
            countLabel.topAnchor.constraint(equalTo: headingLabel.bottomAnchor, constant: 2),
            searchField.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            searchField.centerYAnchor.constraint(equalTo: headingLabel.centerYAnchor),
            searchField.widthAnchor.constraint(equalToConstant: 240),
            searchField.leadingAnchor.constraint(greaterThanOrEqualTo: headingLabel.trailingAnchor, constant: 20),

            viewSelector.leadingAnchor.constraint(equalTo: headingLabel.leadingAnchor),
            viewSelector.topAnchor.constraint(equalTo: countLabel.bottomAnchor, constant: 16),
            sourcePicker.leadingAnchor.constraint(equalTo: viewSelector.trailingAnchor, constant: 12),
            sourcePicker.centerYAnchor.constraint(equalTo: viewSelector.centerYAnchor),
            progressLabel.leadingAnchor.constraint(greaterThanOrEqualTo: headingLabel.leadingAnchor),
            progressLabel.centerYAnchor.constraint(equalTo: viewSelector.centerYAnchor),
            progressLabel.trailingAnchor.constraint(equalTo: scanSpinner.leadingAnchor, constant: -8),
            scanSpinner.centerYAnchor.constraint(equalTo: viewSelector.centerYAnchor),
            scanSpinner.trailingAnchor.constraint(equalTo: cancelScanButton.leadingAnchor, constant: -8),
            cancelScanButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            cancelScanButton.centerYAnchor.constraint(equalTo: viewSelector.centerYAnchor),

            jellyfinSetupBanner.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            jellyfinSetupBanner.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            jellyfinSetupBanner.topAnchor.constraint(equalTo: viewSelector.bottomAnchor, constant: 8),
            jellyfinSetupLabel.leadingAnchor.constraint(equalTo: jellyfinSetupBanner.leadingAnchor, constant: 12),
            jellyfinSetupLabel.centerYAnchor.constraint(equalTo: jellyfinSetupBanner.centerYAnchor),
            jellyfinSetupLabel.trailingAnchor.constraint(lessThanOrEqualTo: jellyfinSetupButton.leadingAnchor, constant: -8),
            jellyfinSetupButton.trailingAnchor.constraint(equalTo: jellyfinSetupBanner.trailingAnchor, constant: -8),
            jellyfinSetupButton.centerYAnchor.constraint(equalTo: jellyfinSetupBanner.centerYAnchor),

            // Table
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            scrollView.topAnchor.constraint(equalTo: content.topAnchor, constant: 135),
            scrollView.bottomAnchor.constraint(equalTo: addBtn.topAnchor, constant: -10),
            gallery.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            gallery.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            gallery.topAnchor.constraint(equalTo: scrollView.topAnchor),
            gallery.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),

            // Empty overlay covers the table area
            emptyOverlay.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            emptyOverlay.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            emptyOverlay.topAnchor.constraint(equalTo: scrollView.topAnchor),
            emptyOverlay.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),

            // Playback actions on the left; folder and scan options on the right.
            addBtn.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            addBtn.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            addBtn.heightAnchor.constraint(equalToConstant: 32),
            addPlayBtn.leadingAnchor.constraint(equalTo: addBtn.trailingAnchor, constant: 8),
            addPlayBtn.bottomAnchor.constraint(equalTo: addBtn.bottomAnchor),
            addPlayBtn.heightAnchor.constraint(equalTo: addBtn.heightAnchor),
            optionsButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            optionsButton.bottomAnchor.constraint(equalTo: addBtn.bottomAnchor),
        ])
    }

    private func buildSourceMenu() {
        let previousID = selectedSourceID
        let wasLocal = localOnly
        sourcePicker.removeAllItems()
        sourcePicker.addItem(withTitle: "All Saved Music")
        sourcePicker.lastItem?.tag = 0
        sourcePicker.addItem(withTitle: "Local Files")
        sourcePicker.lastItem?.tag = 1
        for source in JellyfinSourceStore.all() {
            sourcePicker.menu?.addItem(NSMenuItem(title: source.displayName, action: nil, keyEquivalent: ""))
            sourcePicker.lastItem?.tag = 2
            sourcePicker.lastItem?.representedObject = source.id.uuidString
            sourcePicker.lastItem?.image = JellyfinBrandIcon.image
        }
        sourcePicker.menu?.addItem(.separator())
        sourcePicker.addItem(withTitle: "View Remote Servers…")
        sourcePicker.lastItem?.tag = 12
        if let previousID,
           let item = sourcePicker.itemArray.first(where: { $0.representedObject as? String == previousID.uuidString }) {
            sourcePicker.select(item)
        } else if wasLocal {
            sourcePicker.selectItem(withTag: 1)
        } else {
            selectedSourceID = nil
            localOnly = false
            sourcePicker.selectItem(withTag: 0)
        }
    }

    private func buildOptionsMenu() {
        optionsButton.removeAllItems()
        optionsButton.addItem(withTitle: "Library Options")
        optionsButton.lastItem?.tag = 0
        optionsButton.addItem(withTitle: "Manage Folders…")
        optionsButton.lastItem?.tag = 1
        optionsButton.addItem(withTitle: "View Remote Servers…")
        optionsButton.lastItem?.tag = 4
        optionsButton.addItem(withTitle: "Rescan Changed Files")
        optionsButton.lastItem?.tag = 2
        optionsButton.addItem(withTitle: "Rescan All Folders")
        optionsButton.lastItem?.tag = 3
        optionsButton.selectItem(at: 0)
    }

    @objc private func sourceChanged() {
        switch sourcePicker.selectedItem?.tag {
        case 0:
            selectedSourceID = nil
            localOnly = false
        case 1:
            selectedSourceID = nil
            localOnly = true
        case 2:
            selectedSourceID = (sourcePicker.selectedItem?.representedObject as? String).flatMap(UUID.init(uuidString:))
            localOnly = false
        case 12:
            restoreSourceSelection()
            onViewRemoteServers()
            return
        default: return
        }
        reload()
    }

    private func restoreSourceSelection() {
        if let selectedSourceID,
           let item = sourcePicker.itemArray.first(where: { $0.representedObject as? String == selectedSourceID.uuidString }) {
            sourcePicker.select(item)
        } else {
            sourcePicker.selectItem(withTag: localOnly ? 1 : 0)
        }
    }

    @objc private func optionsChanged() {
        let action = optionsButton.selectedItem?.tag
        optionsButton.selectItem(at: 0)
        switch action {
        case 1: manageFoldersTapped()
        case 4: onViewRemoteServers()
        case 2: rescanChangedTapped()
        case 3: rescanTapped()
        default: break
        }
    }

    // MARK: - Scanner wiring

    private func wireScanner() {
        scanner.onProgress = { [weak self] progress in
            DispatchQueue.main.async {
                self?.handleProgress(progress)
            }
        }
    }

    private func handleProgress(_ p: ScanProgress) {
        progressLabel.stringValue = p.statusText
        progressLabel.toolTip = p.statusText
        scanIsActive = !p.finished
        cancelScanButton.isHidden = p.finished
        cancelScanButton.isEnabled = !p.finished
        if p.finished { scanSpinner.stopAnimation(nil) } else { scanSpinner.startAnimation(nil) }
        scanNeedsReload = true

        if p.finished {
            stopReloadTimer()
            reload()
        } else {
            startReloadTimerIfNeeded()
        }
    }

    private func startReloadTimerIfNeeded() {
        guard reloadTimer == nil else { return }
        reloadTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self, self.scanNeedsReload else { return }
            self.scanNeedsReload = false
            self.reload()
        }
    }

    private func stopReloadTimer() {
        reloadTimer?.invalidate()
        reloadTimer = nil
    }

    // MARK: - Data

    /// Reload from DB preserving selection and scroll position.
    func reload() {
        reloadTask?.cancel()
        reloadGeneration += 1
        let generation = reloadGeneration
        let source: LibraryBrowseSource = localOnly ? .local :
            selectedSourceID.map(LibraryBrowseSource.jellyfin) ?? .all
        let request = LibraryBrowseRequest(
            sort: currentSort, ascending: ascending,
            filter: viewMode == .songs && !filterText.isEmpty ? filterText : nil,
            source: source, galleryQuery: filterText, viewMode: viewMode)
        let loader = browseLoader
        reloadTask = Task { [weak self] in
            guard let result = await loader.load(request) else { return }
            await MainActor.run {
                guard let self, self.reloadGeneration == generation else { return }
                self.applyReload(result)
            }
        }
    }

    private func applyReload(_ result: LibraryBrowseResult) {
        reloadTask = nil
        sourceNames = Dictionary(uniqueKeysWithValues: JellyfinSourceStore.all().map {
            ($0.id, $0.displayName)
        })
        buildSourceMenu()
        let savedSelection = tableView.selectedRowIndexes
        let scrollOrigin = scrollView.documentVisibleRect.origin

        rows = result.rows
        if viewMode == .songs {
            tableView.reloadData()
        } else if let snapshot = result.gallery {
            gallery.reload(snapshot: snapshot, mode: viewMode)
            if let pendingArtistName, viewMode == .artists {
                gallery.selectArtist(named: pendingArtistName)
                self.pendingArtistName = nil
            }
            if let pendingAlbumName, viewMode == .albums {
                gallery.selectAlbum(named: pendingAlbumName, artist: pendingAlbumArtist)
                self.pendingAlbumName = nil
            }
        }

        // Restore selection (best-effort by index)
        let clamped = savedSelection.filteredIndexSet { $0 < rows.count }
        tableView.selectRowIndexes(clamped, byExtendingSelection: false)
        // Restore scroll
        tableView.scroll(scrollOrigin)

        headingLabel.stringValue = ["Songs", "Artists", "Albums"][viewMode.rawValue]
        let count = viewMode == .songs ? rows.count : gallery.displayedCount
        let noun = viewMode == .songs ? "song" : (viewMode == .artists ? "artist" : "album")
        countLabel.stringValue = "\(numberFormatter.string(from: NSNumber(value: count)) ?? String(count)) \(noun)\(count == 1 ? "" : "s")"

        updateFooterActions()
        updateJellyfinSetupBanner()
        updateEmptyOverlay()
    }

    private func updateFooterActions() {
        let albumDetail = viewMode == .albums && gallery.isShowingAlbumDetail
        addBtn.isHidden = albumDetail
        addPlayBtn.isHidden = albumDetail
    }

    private func updateJellyfinSetupBanner() {
        jellyfinSetupBanner.isHidden = true
        jellyfinSetupHeight?.constant = 0
    }

    private func updateEmptyOverlay() {
        let empty = viewMode == .songs ? rows.isEmpty : gallery.displayedCount == 0
        emptyOverlay.isHidden = !empty
        emptyLabel.stringValue = !filterText.isEmpty ? "No matches in your library." :
            (selectedSourceID != nil ? "No music from this Jellyfin server in GlowBobbin yet. Browse the server to add songs." :
             (localOnly ? "Add a folder to build your library." :
              "Add a folder or connect Jellyfin to build your library."))
        emptyButton.isHidden = !filterText.isEmpty
        emptyButton.title = selectedSourceID == nil ? "Manage Folders…" : "View Remote Servers…"
        emptyButton.action = selectedSourceID == nil ? #selector(manageFoldersTapped) : #selector(viewRemoteServersTapped)
    }

    // MARK: - Public API

    /// Skin theming is disabled for now — the browser uses the native table
    /// appearance (proper full-row selection). Kept so the AppDelegate skin
    /// funnel call stays valid and theming can be re-enabled later.
    func applyColors(_ colors: PlaylistColors) {
        self.colors = colors
    }

    /// Preview hook: set filter text and reload.
    func captureShortcut() -> MusicShortcut {
        var shortcut = MusicShortcut(name: "My Library · \(["Songs", "Artists", "Albums"][viewMode.rawValue])", remote: false,
            sourceID: selectedSourceID, category: viewMode.rawValue)
        shortcut.localOnly = localOnly
        shortcut.query = filterText
        shortcut.sort = currentSort.rawValue
        shortcut.ascending = ascending
        shortcut.artist = gallery.shortcutArtist
        shortcut.album = gallery.shortcutAlbum
        shortcut.albumArtist = gallery.shortcutAlbumArtist
        return shortcut
    }

    func restoreShortcut(_ shortcut: MusicShortcut) {
        guard !captureShortcut().hasSameDestination(as: shortcut) else { return }
        selectedSourceID = shortcut.sourceID
        localOnly = shortcut.localOnly
        filterText = shortcut.query
        searchField.stringValue = shortcut.query
        currentSort = SortColumn(rawValue: shortcut.sort) ?? .title
        ascending = shortcut.ascending
        runView(LibraryViewMode(rawValue: shortcut.category) ?? .songs,
                artist: shortcut.artist, album: shortcut.album, albumArtist: shortcut.albumArtist)
    }

    func runFilter(_ text: String) {
        searchField.stringValue = text
        filterText = text
        reload()
    }

    /// Preview hook: select a source by "local", server host, or source UUID.
    func runSource(_ value: String) {
        if value == "local" {
            selectedSourceID = nil
            localOnly = true
        } else if let source = JellyfinSourceStore.all().first(where: {
            $0.id.uuidString == value || $0.serverURL.host == value
        }) {
            selectedSourceID = source.id
            localOnly = false
        } else {
            selectedSourceID = nil
            localOnly = false
        }
        reload()
    }

    /// Show the server that was just selected for import, clearing any local search.
    func selectJellyfinSource(_ id: UUID) {
        selectedSourceID = id
        localOnly = false
        searchField.stringValue = ""
        filterText = ""
        reload()
    }

    func runView(_ mode: LibraryViewMode, artist: String? = nil, album: String? = nil, albumArtist: String? = nil) {
        viewSelector.selectedSegment = mode.rawValue
        viewMode = mode
        pendingArtistName = artist
        pendingAlbumName = album
        pendingAlbumArtist = albumArtist
        updateViewMode()
        reload()
    }

    @objc private func viewChanged() {
        guard let mode = LibraryViewMode(rawValue: viewSelector.selectedSegment) else { return }
        viewMode = mode
        updateViewMode()
        reload()
    }

    private func updateViewMode() {
        onNavigationChanged?()
        scrollView.isHidden = viewMode != .songs
        gallery.isHidden = viewMode == .songs
        searchField.placeholderString = "Filter library…"
    }

    // MARK: - Search field

    func controlTextDidChange(_ obj: Notification) {
        filterText = searchField.stringValue
        reload()
    }

    // MARK: - Sorting

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
        guard let desc = tableView.sortDescriptors.first, let key = desc.key else { return }
        currentSort = sortColumn(for: key)
        ascending = desc.ascending
        reload()
    }

    private func sortColumn(for key: String) -> SortColumn {
        switch key {
        case "artist":      return .artist
        case "album":       return .album
        case "albumArtist": return .albumArtist
        case "trackNo":     return .trackNo
        case "discNo":      return .discNo
        case "year":        return .year
        case "genre":       return .genre
        case "duration":    return .duration
        case "bpm":         return .bpm
        case "key":         return .key
        case "bitrate":     return .bitrate
        case "sampleRate":  return .sampleRate
        default:            return .title
        }
    }

    // MARK: - Table data source

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        LibraryTrackTable.cell(for: rows[row], columnID: tableColumn?.identifier.rawValue ?? "",
                               in: tableView, owner: self, sourceNames: sourceNames,
                               artwork: rowArtwork)
    }

    // MARK: - Actions

    private var selectedRows: [LibraryRow] {
        if viewMode != .songs { return gallery.selectedRows }
        return tableView.selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0] : nil }
    }

    @objc private func addSelected() {
        let picked = selectedRows
        guard !picked.isEmpty else { return }
        onAdd(picked, false)
    }

    @objc private func addAndPlaySelected() {
        let picked = selectedRows
        guard !picked.isEmpty else { return }
        onAdd(picked, true)
    }

    @objc private func manageFoldersTapped() { onManageFolders() }
    @objc private func viewRemoteServersTapped() { onViewRemoteServers() }

    func showRemoteSyncStatus(_ text: String) {
        progressLabel.stringValue = text
        progressLabel.toolTip = text
    }

    @objc private func cancelScanTapped() {
        guard scanIsActive else { return }
        scanner.cancel()
        progressLabel.stringValue = "Cancelling scan…"
        cancelScanButton.isEnabled = false
    }

    @objc private func rescanTapped() {
        let roots = LibrarySettingsStore.roots()
        scanner.rescan(roots: roots)
        startReloadTimerIfNeeded()
    }

    @objc private func rescanChangedTapped() {
        scanner.rescanChanged(roots: LibrarySettingsStore.roots())
        startReloadTimerIfNeeded()
    }

    // MARK: - Column selector

    /// Right-clicking the header toggles columns. AppKit's autosave persists
    /// visibility, order and widths, so nothing extra needs storing.
    private func makeColumnMenu() -> NSMenu {
        LibraryTrackTable.columnMenu(for: tableView)
    }

    // MARK: - Context menu

    private func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "Play Now", action: #selector(ctxPlayNow), keyEquivalent: "")
        menu.addItem(withTitle: "Play Next", action: #selector(ctxPlayNext), keyEquivalent: "")
        menu.addItem(withTitle: "Add to Playlist", action: #selector(ctxAdd), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Play Album", action: #selector(ctxPlayAlbum), keyEquivalent: "")
        menu.addItem(withTitle: "Play Artist", action: #selector(ctxPlayArtist), keyEquivalent: "")
        menu.addItem(withTitle: "Add Album to Playlist", action: #selector(ctxAddAlbum), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Rescan Song", action: #selector(ctxRescanSong), keyEquivalent: "")
        menu.addItem(withTitle: "Rescan Folder", action: #selector(ctxRescanFolder), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Fetch Album Art", action: #selector(ctxFetchArt), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Remove from Library", action: #selector(ctxRemove), keyEquivalent: "")
        menu.addItem(withTitle: "Show in Finder", action: #selector(ctxShowInFinder), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Download", action: #selector(ctxDownload), keyEquivalent: "")
        menu.addItem(withTitle: "Remove Download", action: #selector(ctxRemoveDownload), keyEquivalent: "")
        menu.items.forEach { $0.target = self }
        return menu
    }

    /// The whole album the clicked track belongs to, in disc/track order.
    private var clickedAlbumRows: [LibraryRow] {
        guard let row = contextRows.first, let album = row.album, !album.isEmpty else { return [] }
        if let reference = row.remoteReference {
            return database.remoteRelatedRows(reference: reference, album: album, artist: nil)
        }
        return database.rows(album: album, artist: row.albumArtist ?? row.artist)
    }

    private var clickedArtistRows: [LibraryRow] {
        guard let row = contextRows.first,
              let artist = row.albumArtist ?? row.artist, !artist.isEmpty else { return [] }
        if let reference = row.remoteReference {
            return database.remoteRelatedRows(reference: reference, album: nil, artist: artist)
        }
        return database.rows(artist: artist)
    }

    @objc private func ctxPlayAlbum() {
        let rows = clickedAlbumRows
        guard !rows.isEmpty else { return }
        onAdd(rows, true)          // plays from the first track of the album
    }

    @objc private func ctxPlayArtist() {
        let rows = clickedArtistRows
        guard !rows.isEmpty else { return }
        onAdd(rows, true)
    }

    @objc private func ctxAddAlbum() {
        let rows = clickedAlbumRows
        guard !rows.isEmpty else { return }
        onAdd(rows, false)
    }

    @objc private func ctxRescanSong() {
        rescanRows(contextRows)
    }

    @objc private func ctxRescanFolder() {
        let folders = Set(contextRows.filter { $0.remoteReference == nil }
            .map { URL(fileURLWithPath: $0.path).deletingLastPathComponent().path })
        let tracks = folders.flatMap { database.rows(inDirectory: $0) }
        rescanRows(tracks)
    }

    private func rescanRows(_ tracks: [LibraryRow]) {
        let tracks = tracks.filter { $0.remoteReference == nil }
        guard !tracks.isEmpty else { return }
        for row in tracks { artwork.invalidate(row: row) }
        scanner.rescan(paths: tracks.map(\.path))
    }

    /// Preview scan states without scanning a user's music folders.
    func previewScanStatus(_ state: String) {
        handleProgress(ScanProgress(indexed: 1250, tagged: 42, failed: 1, total: 1250,
                                    finished: state == "complete" || state == "cancelled",
                                    indexing: state == "indexing", cancelled: state == "cancelled",
                                    pending: 100))
        stopReloadTimer()
    }

    /// Explicit per-track fetch: bypasses the opt-in, because right-clicking
    /// "Fetch Album Art" *is* the consent.
    @objc private func ctxFetchArt() {
        let picked = contextRows.filter { $0.remoteReference == nil }
        guard !picked.isEmpty else { return }
        let maxPixel = 28 * (tableView.window?.backingScaleFactor ?? 2)
        Task { [weak self] in
            guard let self else { return }
            for row in picked {
                self.artwork.invalidate(row: row)
                _ = await self.artwork.onlineArtwork(for: row, maxPixel: maxPixel, force: true)
            }
            await MainActor.run { self.tableView.reloadData() }
        }
    }

    /// Rows the context menu acts on: the right-clicked row alone, unless it is
    /// part of the current multi-selection (then act on the whole selection).
    private var contextRows: [LibraryRow] {
        let clicked = tableView.clickedRow
        guard rows.indices.contains(clicked) else { return selectedRows }
        if tableView.selectedRowIndexes.contains(clicked) { return selectedRows }
        return [rows[clicked]]
    }

    private func downloadRows(_ rows: [LibraryRow]) { onDownload?(rows) }
    @objc private func ctxDownload() { downloadRows(contextRows) }
    @objc private func ctxRemoveDownload() { onRemoveDownload?(contextRows) }

    private func removeFromLibrary(_ rows: [LibraryRow]) {
        let references = rows.compactMap(\.remoteReference)
        guard !references.isEmpty, database.removeRemoteItems(references) else { return }
        reload()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(ctxDownload) {
            let state = downloadState?(contextRows) ?? ""
            menuItem.title = state == "Downloaded" ? "Downloaded" : state == "Downloading…" ? state : "Download"
            return state == "Download"
        }
        if menuItem.action == #selector(ctxRemoveDownload) {
            let state = downloadState?(contextRows) ?? ""
            menuItem.title = state == "Downloading…" ? "Cancel Download" : "Remove Download"
            return state == "Downloading…" || contextRows.contains { $0.remoteReference.flatMap { JellyfinDownloads.shared.localURL(for: $0) } != nil }
        }
        if menuItem.action == #selector(ctxRemove) {
            return contextRows.contains { $0.remoteReference != nil }
        }
        return true
    }

    @objc private func ctxRemove() { removeFromLibrary(contextRows) }

    @objc private func ctxPlayNow()  { let r = contextRows; if !r.isEmpty { onAdd(r, true) } }
    @objc private func ctxPlayNext() { let r = contextRows; if !r.isEmpty { onPlayNext(r) } }
    @objc private func ctxAdd()      { let r = contextRows; if !r.isEmpty { onAdd(r, false) } }
    @objc private func ctxShowInFinder() {
        let urls = contextRows.filter { $0.remoteReference == nil }.map { URL(fileURLWithPath: $0.path) }
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    // MARK: - Drag source

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard rows.indices.contains(row) else { return nil }
        if rows[row].remoteReference != nil {
            return LibraryDraggedTrack(row: rows[row]).pasteboardItem()
        }
        return URL(fileURLWithPath: rows[row].path) as NSURL
    }
}

// MARK: - IndexSet helper

private extension IndexSet {
    func filteredIndexSet(includeInteger predicate: (Int) -> Bool) -> IndexSet {
        var out = IndexSet()
        for i in self where predicate(i) { out.insert(i) }
        return out
    }
}


/// Reusable row cells. A 30k-track library recycles these constantly while
/// scrolling, so they are built once and refilled rather than rebuilt.
final class LibraryTextCell: NSView {
    static let reuseID = NSUserInterfaceItemIdentifier("LibraryTextCell")
    let label = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        // A bare label draws its text at the top of the cell, which sits high
        // against the 28pt artwork; center it so the row reads as one line.
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) unused") }
}

final class LibraryArtCell: NSView {
    static let reuseID = NSUserInterfaceItemIdentifier("LibraryArtCell")
    let imageView = NSImageView()
    /// The track currently shown, so a late async thumbnail can tell whether
    /// the cell has since been recycled onto a different row.
    var representedPath = ""

    init() {
        super.init(frame: .zero)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 2
        imageView.layer?.masksToBounds = true
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)
        // Inset so rows' covers don't butt together into a continuous strip.
        let pad: CGFloat = 3
        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: topAnchor, constant: pad),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -pad),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) unused") }
}
