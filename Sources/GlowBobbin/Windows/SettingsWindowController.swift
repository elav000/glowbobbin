import AppKit

/// Native preferences window for options that used to live in the Settings
/// menu. It deliberately keeps the controls close to the data they affect:
/// playback/visual behavior, Library scanning and artwork, and skin caching.
final class SettingsWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    private let scanner: LibraryScanner
    private var visSettings: VisSettings
    private var scrollSpeed: PlaylistScrollSpeed
    private let onGeneralChange: (VisSettings, PlaylistScrollSpeed) -> Void
    private let onLibraryChange: () -> Void
    private var roots: [URL] = []
    private var actionTargets: [ClosureTarget] = []
    private let rootsTable = NSTableView()
    private let rootsScroll = NSScrollView()
    private let libraryStatus = NSTextField(labelWithString: "")
    private let remoteCacheSize = NSTextField(labelWithString: "")
    private var remoteClearButton: NSButton?
    var onRemoveAllDownloads: (() -> Void)?
    private let downloadedMusicSize = NSTextField(labelWithString: "")
    private var removeDownloadsButton: NSButton?
    private let remoteMetadataSize = NSTextField(labelWithString: "")
    private var remoteMetadataClearButton: NSButton?
    private var remoteCacheStatsTask: Task<Void, Never>?
    private var modePopup: NSPopUpButton?
    private let tabs = NSTabView()
    private let sectionSelector = NSSegmentedControl(labels: ["General", "Library", "Remote Servers", "Skins"],
        trackingMode: .selectOne, target: nil, action: nil)
    weak var presentationWindow: NSWindow?
    private var remoteSettingsStack: NSStackView?
    private weak var installedServerManagement: NSView?

    func installServerManagement(_ view: NSView) {
        guard installedServerManagement !== view else { return }
        remoteSettingsStack?.insertArrangedSubview(view, at: 0)
        installedServerManagement = view
    }

    func prepareForPresentation() {
        reloadRoots()
        refreshRemoteCacheSizes()
        syncVisualizationMode(VisSettingsStore.load().mode)
    }

    init(scanner: LibraryScanner,
         visSettings: VisSettings,
         scrollSpeed: PlaylistScrollSpeed,
         onGeneralChange: @escaping (VisSettings, PlaylistScrollSpeed) -> Void,
         onLibraryChange: @escaping () -> Void) {
        self.scanner = scanner
        self.visSettings = visSettings
        self.scrollSpeed = scrollSpeed
        self.onGeneralChange = onGeneralChange
        self.onLibraryChange = onLibraryChange
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 430),
                           styleMask: [.titled, .closable, .resizable],
                           backing: .buffered, defer: false)
        win.title = "GlowBobbin Settings"
        win.center()
        win.setFrameAutosaveName("GlowBobbinSettingsWindow")
        super.init(window: win)
        buildUI()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func showWindow(_ sender: Any?) {
        prepareForPresentation()
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(sender)
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }
        let heading = NSTextField(labelWithString: "Settings")
        heading.font = .systemFont(ofSize: 27, weight: .bold)
        heading.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(heading)
        sectionSelector.selectedSegment = 0
        sectionSelector.target = self
        sectionSelector.action = #selector(sectionChanged)
        sectionSelector.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(sectionSelector)
        tabs.tabViewType = .noTabsNoBorder
        tabs.translatesAutoresizingMaskIntoConstraints = false
        tabs.addTabViewItem(tab("General", view: generalView()))
        tabs.addTabViewItem(tab("Library", view: libraryView()))
        tabs.addTabViewItem(tab("Remote Servers", view: remoteServersView()))
        tabs.addTabViewItem(tab("Skins", view: skinsView()))
        content.addSubview(tabs)
        NSLayoutConstraint.activate([
            tabs.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            tabs.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            heading.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            heading.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            sectionSelector.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            sectionSelector.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 16),
            tabs.topAnchor.constraint(equalTo: sectionSelector.bottomAnchor, constant: 12),
            tabs.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16)
        ])
    }

    private func tab(_ title: String, view: NSView) -> NSTabViewItem {
        let item = NSTabViewItem(identifier: title)
        item.view = view
        item.label = title
        return item
    }

    private func sectionLabel(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .boldSystemFont(ofSize: 13)
        return label
    }

    private func popup<T: CaseIterable & RawRepresentable & Equatable>(_ values: T.AllCases,
                                                            selected: T,
                                                            action: @escaping (T) -> Void) -> NSPopUpButton where T.RawValue == String {
        let button = NSPopUpButton()
        for value in values { button.addItem(withTitle: value.rawValue.prefix(1).uppercased() + value.rawValue.dropFirst()) }
        button.selectItem(at: values.firstIndex(of: selected).map { values.distance(from: values.startIndex, to: $0) } ?? 0)
        let target = ClosureTarget { [weak button] in
            guard let button, let index = button.indexOfSelectedItem as Int?,
                  index >= 0, index < values.count else { return }
            action(values[values.index(values.startIndex, offsetBy: index)])
        }
        actionTargets.append(target); button.target = target
        button.action = #selector(ClosureTarget.invoke)
        return button
    }

    private func generalView() -> NSView {
        let view = NSView()
        let mode = popup(VisualizationMode.allCases, selected: visSettings.mode) { [weak self] in
            self?.visSettings.mode = $0; self?.saveGeneral()
        }
        modePopup = mode
        let analyzer = popup(FalloffSpeed.allCases, selected: visSettings.barFalloff) { [weak self] in
            self?.visSettings.barFalloff = $0; self?.saveGeneral()
        }
        let peak = popup(FalloffSpeed.allCases, selected: visSettings.peakFalloff) { [weak self] in
            self?.visSettings.peakFalloff = $0; self?.saveGeneral()
        }
        let scroll = popup(PlaylistScrollSpeed.allCases, selected: scrollSpeed) { [weak self] in
            self?.scrollSpeed = $0; self?.saveGeneral()
        }
        let peaks = NSButton(checkboxWithTitle: "Show analyzer peaks", target: nil, action: nil)
        peaks.state = visSettings.showPeaks ? .on : .off
        let peaksTarget = ClosureTarget { [weak self, weak peaks] in
            self?.visSettings.showPeaks = peaks?.state == .on; self?.saveGeneral()
        }
        actionTargets.append(peaksTarget); peaks.target = peaksTarget
        peaks.action = #selector(ClosureTarget.invoke)
        let stack = NSStackView(views: [sectionLabel("Visualization"), row("Mode", mode), row("Analyzer falloff", analyzer), row("Peak falloff", peak), peaks,
                                        sectionLabel("Playlist"), row("Scroll speed", scroll)])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 18),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -18)
        ])
        return view
    }

    private func row(_ title: String, _ control: NSView) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.widthAnchor.constraint(equalToConstant: 150).isActive = true
        let stack = NSStackView(views: [label, control])
        stack.orientation = .horizontal; stack.spacing = 10
        return stack
    }

    private func saveGeneral() {
        onGeneralChange(visSettings, scrollSpeed)
    }

    func syncVisualizationMode(_ mode: VisualizationMode) {
        visSettings.mode = mode
        if let index = VisualizationMode.allCases.firstIndex(of: mode) {
            modePopup?.selectItem(at: index)
        }
    }

    private func libraryView() -> NSView {
        let view = NSView()
        let heading = sectionLabel("Library folders")
        rootsTable.addTableColumn(NSTableColumn(identifier: .init("path")))
        rootsTable.tableColumns[0].title = "Folder"
        rootsTable.dataSource = self; rootsTable.delegate = self
        rootsScroll.documentView = rootsTable; rootsScroll.hasVerticalScroller = true
        rootsScroll.translatesAutoresizingMaskIntoConstraints = false
        let add = NSButton(title: "Add Folder…", target: self, action: #selector(addFolder))
        let remove = NSButton(title: "Remove", target: self, action: #selector(removeFolder))
        let changed = NSButton(title: "Rescan Changed", target: self, action: #selector(rescanChanged))
        changed.toolTip = "Check indexed files without walking the folders"
        let full = NSButton(title: "Full Rescan", target: self, action: #selector(fullRescan))
        let buttons = NSStackView(views: [add, remove, changed, full]); buttons.spacing = 8
        libraryStatus.textColor = .secondaryLabelColor
        let artwork = sectionLabel("Artwork")
        let fetch = checkbox("Fetch album art on import", get: { LibrarySettingsStore.fetchArtworkOnline }, set: { LibrarySettingsStore.fetchArtworkOnline = $0 })
        let saveFetched = checkbox("Save fetched art in album folders", get: { LibrarySettingsStore.saveArtworkToFolder }, set: { LibrarySettingsStore.saveArtworkToFolder = $0 })
        let saveEmbedded = checkbox("Save embedded art in album folders", get: { LibrarySettingsStore.saveEmbeddedArtworkToFolder }, set: { LibrarySettingsStore.saveEmbeddedArtworkToFolder = $0 })
        let stack = NSStackView(views: [heading, rootsScroll, buttons, libraryStatus, artwork, fetch, saveFetched, saveEmbedded])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 9
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18), stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 16), stack.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -12),
            rootsScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 130), rootsScroll.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        return view
    }

    private func checkbox(_ title: String, get: @escaping () -> Bool, set: @escaping (Bool) -> Void) -> NSButton {
        let button = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        button.state = get() ? .on : .off
        let target = ClosureTarget { [weak button] in set(button?.state == .on) }
        actionTargets.append(target); button.target = target
        button.action = #selector(ClosureTarget.invoke)
        return button
    }

    private func skinsView() -> NSView {
        let view = NSView()
        let cache = NSButton(checkboxWithTitle: "Cache loaded skins in Application Support", target: nil, action: nil)
        cache.state = SkinStore.cacheLoadedSkins ? .on : .off
        let cacheTarget = ClosureTarget { [weak cache] in SkinStore.cacheLoadedSkins = cache?.state == .on }
        actionTargets.append(cacheTarget); cache.target = cacheTarget
        cache.action = #selector(ClosureTarget.invoke)
        let note = NSTextField(wrappingLabelWithString: "Cached skins remain available if the original download or removable drive is unavailable.")
        note.textColor = .secondaryLabelColor
        let open = NSButton(title: "Show Cached Skins in Finder", target: self, action: #selector(showSkinsFolder))
        let stack = NSStackView(views: [sectionLabel("Skin storage"), cache, note, open])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(stack)
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18), stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 18), stack.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -18)])
        return view
    }

    private func remoteServersView() -> NSView {
        let view = SettingsDocumentView()
        let cache = checkbox("Cache album artwork on disk", get: {
            JellyfinArtworkCache.isEnabled
        }, set: { [weak self] enabled in
            JellyfinArtworkCache.isEnabled = enabled
            self?.refreshRemoteCacheSizes()
        })
        let note = NSTextField(wrappingLabelWithString:
            "Cached artwork remains available between launches and reduces requests to Jellyfin. When disabled, artwork is kept in memory only while GlowBobbin is running.")
        note.textColor = .secondaryLabelColor
        note.maximumNumberOfLines = 0
        note.preferredMaxLayoutWidth = 500
        remoteCacheSize.textColor = .secondaryLabelColor
        let clear = NSButton(title: "Clear Artwork Cache", target: self,
                             action: #selector(clearRemoteArtworkCache))
        remoteClearButton = clear
        let metadataNote = NSTextField(wrappingLabelWithString:
            "Catalog and playlist snapshots make remote views available immediately and while disconnected. Clearing them does not sign you out or remove songs saved to the Library.")
        metadataNote.textColor = .secondaryLabelColor
        metadataNote.maximumNumberOfLines = 0
        metadataNote.preferredMaxLayoutWidth = 500
        remoteMetadataSize.textColor = .secondaryLabelColor
        let clearMetadata = NSButton(title: "Clear Metadata Cache", target: self,
                                     action: #selector(clearRemoteMetadataCache))
        remoteMetadataClearButton = clearMetadata
        let removeDownloads = NSButton(title: "Remove All Downloads…", target: self, action: #selector(removeAllDownloads))
        removeDownloadsButton = removeDownloads
        downloadedMusicSize.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [sectionLabel("Downloaded music"), downloadedMusicSize, removeDownloads,
                                        sectionLabel("Album artwork"), cache, note,
                                        remoteCacheSize, clear,
                                        sectionLabel("Catalog metadata"), metadataNote,
                                        remoteMetadataSize, clearMetadata])
        remoteSettingsStack = stack
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -18),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -18)
        ])
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = view
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        return scroll
    }

    private func refreshRemoteCacheSizes() {
        remoteCacheStatsTask?.cancel()
        remoteCacheSize.stringValue = "Downloaded artwork: Calculating…"
        remoteMetadataSize.stringValue = "Catalogs and playlists: Calculating…"
        let artworkCache = JellyfinArtworkCache()
        let catalogCache = JellyfinCatalogCache()
        remoteCacheStatsTask = Task { [weak self] in
            let sizes = await Task.detached(priority: .utility) {
                let artwork = artworkCache.sizeInBytes()
                let metadata = catalogCache.sizeInBytes() + JellyfinPlaylistCache.sizeInBytes()
                return (artwork, metadata, JellyfinDownloads.shared.sizeInBytes())
            }.value
            guard !Task.isCancelled, let self else { return }
            self.remoteCacheSize.stringValue = "Downloaded artwork: \(self.formattedSize(sizes.0))"
            self.remoteMetadataSize.stringValue = "Catalogs and playlists: \(self.formattedSize(sizes.1))"
            self.remoteClearButton?.isEnabled = sizes.0 > 0
            self.remoteMetadataClearButton?.isEnabled = sizes.1 > 0
            self.downloadedMusicSize.stringValue = "Original audio: \(self.formattedSize(sizes.2))"
            self.removeDownloadsButton?.isEnabled = sizes.2 > 0
        }
    }

    private func formattedSize(_ bytes: Int64) -> String {
        bytes == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    @objc private func removeAllDownloads() {
        guard let window = presentationWindow ?? window else { return }
        let alert = NSAlert()
        alert.messageText = "Remove all downloaded music?"
        alert.informativeText = "Music stays in your Library and will stream from Jellyfin."
        alert.addButton(withTitle: "Remove Downloads")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.onRemoveAllDownloads?()
            self?.refreshRemoteCacheSizes()
        }
    }

    @objc private func clearRemoteArtworkCache() {
        remoteCacheStatsTask?.cancel()
        remoteClearButton?.isEnabled = false
        remoteCacheSize.stringValue = "Downloaded artwork: Clearing…"
        let cache = JellyfinArtworkCache()
        remoteCacheStatsTask = Task { [weak self] in
            await Task.detached(priority: .utility) { cache.clear() }.value
            guard !Task.isCancelled, let self else { return }
            self.refreshRemoteCacheSizes()
        }
    }

    @objc private func clearRemoteMetadataCache() {
        remoteCacheStatsTask?.cancel()
        remoteMetadataClearButton?.isEnabled = false
        remoteMetadataSize.stringValue = "Catalogs and playlists: Clearing…"
        let catalogCache = JellyfinCatalogCache()
        remoteCacheStatsTask = Task { [weak self] in
            await Task.detached(priority: .utility) {
                catalogCache.clear()
                JellyfinPlaylistCache.clear()
            }.value
            guard !Task.isCancelled, let self else { return }
            self.refreshRemoteCacheSizes()
        }
    }

    @objc private func sectionChanged() {
        tabs.selectTabViewItem(at: sectionSelector.selectedSegment)
    }

    func runTab(_ name: String) {
        guard let index = tabs.tabViewItems.firstIndex(where: {
            $0.label.caseInsensitiveCompare(name) == .orderedSame
        }) else { return }
        sectionSelector.selectedSegment = index
        tabs.selectTabViewItem(at: index)
    }

    private func reloadRoots() { roots = LibrarySettingsStore.roots(); rootsTable.reloadData() }
    func numberOfRows(in tableView: NSTableView) -> Int { roots.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? { NSTableCellView(textCell: roots[row].path) }

    @objc private func addFolder() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = true
        panel.beginSheetModal(for: presentationWindow ?? window!) { [weak self] response in
            guard response == .OK, let self else { return }
            panel.urls.forEach { LibrarySettingsStore.addRoot($0) }
            self.reloadRoots(); self.scanner.scan(roots: LibrarySettingsStore.roots()); self.onLibraryChange()
        }
    }
    @objc private func removeFolder() { let i = rootsTable.selectedRow; guard i >= 0 else { return }; LibrarySettingsStore.removeRoot(roots[i]); reloadRoots(); onLibraryChange() }
    @objc private func rescanChanged() { scanner.rescanChanged(roots: LibrarySettingsStore.roots()); libraryStatus.stringValue = "Checking indexed files…" }
    @objc private func fullRescan() { scanner.rescan(roots: LibrarySettingsStore.roots()); libraryStatus.stringValue = "Scanning folders…" }
    @objc private func showSkinsFolder() { try? FileManager.default.createDirectory(at: SkinStore.cacheDirectory, withIntermediateDirectories: true); NSWorkspace.shared.activateFileViewerSelecting([SkinStore.cacheDirectory]) }
}

private final class ClosureTarget: NSObject {
    let block: () -> Void
    init(_ block: @escaping () -> Void) { self.block = block }
    @objc func invoke() { block() }
}

private extension NSTableCellView {
    convenience init(textCell text: String) {
        self.init(frame: .zero)
        let field = NSTextField(labelWithString: text); field.translatesAutoresizingMaskIntoConstraints = false
        addSubview(field); NSLayoutConstraint.activate([field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6), field.centerYAnchor.constraint(equalTo: centerYAnchor)])
    }
}

private final class SettingsDocumentView: NSView {
    override var isFlipped: Bool { true }
}
