import AppKit

/// One presentation window; each destination retains its existing data controller.
final class MusicWorkspaceWindowController: NSWindowController {
    enum Destination: String, CaseIterable { case library = "Library", browse = "Browse", settings = "Settings" }
    private let shortcutStore: MusicShortcutStore
    private var shortcuts: [MusicShortcut] = []
    private let shortcutList = ShortcutDocumentStack()
    private let shortcutScroll = NSScrollView()
    private let shortcutHeading = NSButton(title: "▾ Shortcuts", target: nil, action: nil)
    private let saveShortcutButton = NSButton(title: "+", target: nil, action: nil)
    private let pane = NSView()
    private let downloadProgress = NSTextField(wrappingLabelWithString: "")
    func setDownloadStatus(_ text: String) {
        downloadProgress.stringValue = text
        downloadProgress.toolTip = text
    }
    private var views: [Destination: NSView] = [:]
    private let sourcePicker = NSPopUpButton()
    private let connectionButton = NSButton(title: "", target: nil, action: nil)
    private let filterHost = NSView()
    private var filterHeight: NSLayoutConstraint!
    private var filters: [Destination: NSPopUpButton] = [:]
    private let sourceLabel = NSTextField(labelWithString: "Source")
    private let collectionLabel = NSTextField(labelWithString: "Collection")
    private var collectionLabelHeight: NSLayoutConstraint!
    private var categoryButtons: [NSButton] = []
    private var libraryController: LibraryBrowserWindowController?
    private var remoteController: JellyfinRemoteBrowserWindowController?
    private var musicDestination: Destination = .library
    private let onSelect: (Destination) -> Void
    private(set) var selected: Destination = .library

    init(defaults: UserDefaults = .standard, onSelect: @escaping (Destination) -> Void) {
        shortcutStore = MusicShortcutStore(defaults: defaults)
        shortcuts = shortcutStore.load()
        self.onSelect = onSelect
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 720),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = "GlowBobbin"
        window.contentMinSize = NSSize(width: 1040, height: 560)
        window.center()
        window.setFrameAutosaveName("GlowBobbinMusicWorkspace")
        super.init(window: window)
        let sidebar = NSVisualEffectView()
        sidebar.material = .sidebar
        sidebar.blendingMode = .behindWindow
        let content = window.contentView!
        for view in [sidebar, pane] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: content.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: 230),
            pane.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            pane.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            pane.topAnchor.constraint(equalTo: content.topAnchor),
            pane.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])
        downloadProgress.font = .systemFont(ofSize: 11)
        downloadProgress.textColor = .secondaryLabelColor
        downloadProgress.maximumNumberOfLines = 3
        downloadProgress.translatesAutoresizingMaskIntoConstraints = false
        sidebar.addSubview(downloadProgress)
        NSLayoutConstraint.activate([
            downloadProgress.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 20),
            downloadProgress.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -20),
            downloadProgress.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -68)
        ])
        sourcePicker.addItems(withTitles: ["My Library", "Remote · Jellyfin"])
        sourcePicker.target = self
        sourcePicker.action = #selector(sourceChanged)
        sourcePicker.toolTip = "My Library contains local files and explicitly saved remote music. Remote browses the server without saving."
        for label in [sourceLabel, collectionLabel] {
            label.font = .systemFont(ofSize: 12, weight: .medium)
            label.textColor = .secondaryLabelColor
        }
        sourcePicker.alignment = .left
        sourcePicker.cell?.lineBreakMode = .byTruncatingTail
        connectionButton.target = self
        connectionButton.action = #selector(toggleConnection)
        connectionButton.bezelStyle = .rounded
        connectionButton.isBordered = false
        for view in [sourcePicker, connectionButton, sourceLabel, collectionLabel, filterHost] {
            view.translatesAutoresizingMaskIntoConstraints = false
            sidebar.addSubview(view)
        }
        filterHeight = filterHost.heightAnchor.constraint(equalToConstant: 28)
        collectionLabelHeight = collectionLabel.heightAnchor.constraint(equalToConstant: 16)
        NSLayoutConstraint.activate([
            filterHost.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 12),
            filterHost.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -12),
            filterHost.topAnchor.constraint(equalTo: collectionLabel.bottomAnchor, constant: 6),
            sourceLabel.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 16),
            sourceLabel.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 16),
            collectionLabel.leadingAnchor.constraint(equalTo: sourceLabel.leadingAnchor),
            collectionLabel.topAnchor.constraint(equalTo: sourcePicker.bottomAnchor, constant: 16),
            collectionLabelHeight,
            filterHeight,
            sourcePicker.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 12),
            sourcePicker.trailingAnchor.constraint(equalTo: connectionButton.leadingAnchor, constant: -4),
            connectionButton.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -12),
            connectionButton.centerYAnchor.constraint(equalTo: sourcePicker.centerYAnchor),
            connectionButton.widthAnchor.constraint(equalToConstant: 24),
            connectionButton.heightAnchor.constraint(equalToConstant: 24),
            sourcePicker.topAnchor.constraint(equalTo: sourceLabel.bottomAnchor, constant: 6),
            sourcePicker.heightAnchor.constraint(equalToConstant: 26)
        ])
        let sourceSeparator = NSBox()
        sourceSeparator.boxType = .separator
        sourceSeparator.translatesAutoresizingMaskIntoConstraints = false
        sidebar.addSubview(sourceSeparator)
        NSLayoutConstraint.activate([
            sourceSeparator.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 12),
            sourceSeparator.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -12),
            sourceSeparator.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 135),
            sourceSeparator.heightAnchor.constraint(equalToConstant: 1)
        ])
        var previous: NSView = sourceSeparator
        let titles = ["Songs", "Artists", "Albums", "All Playlists", "Folders", "Settings"]
        let symbols = ["music.note", "person.2", "square.stack", "music.note.list", "folder", "gearshape"]
        for (index, title) in titles.enumerated() {
            let button = NSButton(title: title, target: self, action: #selector(navigate(_:)))
            button.cell = SidebarNavigationCell(textCell: title)
            button.target = self
            button.action = #selector(navigate(_:))
            button.tag = index
            button.image = NSImage(systemSymbolName: symbols[index], accessibilityDescription: nil)
            button.imagePosition = .imageLeading
            button.alignment = .left
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.cornerRadius = 6
            button.font = .systemFont(ofSize: 14, weight: .medium)
            button.translatesAutoresizingMaskIntoConstraints = false
            sidebar.addSubview(button)
            NSLayoutConstraint.activate([
                button.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 12),
                button.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -12),
                button.heightAnchor.constraint(equalToConstant: 36)
            ])
            if index == 5 {
                button.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -16).isActive = true
            } else {
                button.topAnchor.constraint(equalTo: previous.bottomAnchor, constant: index == 3 ? 22 : 6).isActive = true
            }
            previous = button
            categoryButtons.append(button)
        }
        shortcutHeading.target = self
        shortcutHeading.action = #selector(toggleShortcuts)
        shortcutHeading.isBordered = false
        shortcutHeading.alignment = .left
        shortcutHeading.font = .systemFont(ofSize: 14, weight: .medium)
        saveShortcutButton.target = self
        saveShortcutButton.action = #selector(saveCurrentView)
        saveShortcutButton.isBordered = false
        saveShortcutButton.toolTip = "Save Current View…"
        saveShortcutButton.setAccessibilityLabel("Save Current View")
        shortcutList.orientation = .vertical
        shortcutList.alignment = .leading
        shortcutList.spacing = 6
        shortcutScroll.documentView = shortcutList
        shortcutScroll.hasVerticalScroller = true
        shortcutScroll.autohidesScrollers = true
        shortcutScroll.drawsBackground = false
        for view in [shortcutHeading, saveShortcutButton, shortcutScroll] {
            view.translatesAutoresizingMaskIntoConstraints = false
            sidebar.addSubview(view)
        }
        shortcutList.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            shortcutHeading.topAnchor.constraint(equalTo: categoryButtons[4].bottomAnchor, constant: 18),
            shortcutHeading.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 16),
            saveShortcutButton.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -12),
            saveShortcutButton.centerYAnchor.constraint(equalTo: shortcutHeading.centerYAnchor),
            saveShortcutButton.widthAnchor.constraint(equalToConstant: 24),
            shortcutScroll.topAnchor.constraint(equalTo: shortcutHeading.bottomAnchor, constant: 6),
            shortcutScroll.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 12),
            shortcutScroll.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -12),
            shortcutScroll.bottomAnchor.constraint(equalTo: downloadProgress.topAnchor, constant: -12),
            shortcutList.leadingAnchor.constraint(equalTo: shortcutScroll.contentView.leadingAnchor),
            shortcutList.topAnchor.constraint(equalTo: shortcutScroll.contentView.topAnchor),
            shortcutList.widthAnchor.constraint(equalTo: shortcutScroll.widthAnchor)
        ])
        rebuildShortcuts()
        updateNavigation()

    }

    required init?(coder: NSCoder) { fatalError() }

    func install(_ controller: NSWindowController, at destination: Destination) {
        guard views[destination] == nil, let view = controller.window?.contentView else { return }
        if let library = controller as? LibraryBrowserWindowController {
            libraryController = library
            library.useSidebarNavigation()
            installFilter(library.sidebarFilter, at: .library)
            library.onNavigationChanged = { [weak self] in self?.updateNavigation() }
        }
        if let remote = controller as? JellyfinRemoteBrowserWindowController {
            remoteController = remote
            remote.useSidebarNavigation()
            installFilter(remote.sidebarFilter, at: .browse)
            remote.onNavigationChanged = { [weak self] in self?.updateNavigation() }
        }
        controller.window?.orderOut(nil)
        controller.window?.contentView = nil
        view.translatesAutoresizingMaskIntoConstraints = false
        pane.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: pane.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
            view.topAnchor.constraint(equalTo: pane.topAnchor),
            view.bottomAnchor.constraint(equalTo: pane.bottomAnchor)
        ])
        views[destination] = view
        view.isHidden = destination != selected
    }

    private func installFilter(_ filter: NSPopUpButton, at destination: Destination) {
        filter.removeFromSuperview()
        for constraint in filter.constraints where constraint.firstAttribute == .width { constraint.isActive = false }
        filter.setContentHuggingPriority(.defaultLow, for: .horizontal)
        filter.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        filter.alignment = .left
        filter.cell?.lineBreakMode = .byTruncatingTail
        filter.translatesAutoresizingMaskIntoConstraints = false
        filterHost.addSubview(filter)
        NSLayoutConstraint.activate([
            filter.leadingAnchor.constraint(equalTo: filterHost.leadingAnchor),
            filter.trailingAnchor.constraint(equalTo: filterHost.trailingAnchor),
            filter.centerYAnchor.constraint(equalTo: filterHost.centerYAnchor)
        ])
        filter.setAccessibilityLabel(destination == .browse ? "Music collection" : "Saved music filter")
        filters[destination] = filter
    }

    func show(_ destination: Destination) {
        selected = destination
        if shortcuts.isEmpty, ProcessInfo.processInfo.environment["GLOWBOBBIN_SHORTCUT_SAMPLE"] == "1",
           ProcessInfo.processInfo.environment["GLOWBOBBIN_REMOTE_RENDER"] != nil,
           let shortcut = remoteController?.captureShortcut() {
            var example = shortcut
            example.name = "Favorite Albums"
            shortcuts = [example]
            example.id = UUID()
            example.name = "BT on nas"
            example.query = "BT"
            shortcuts.append(example)
            rebuildShortcuts()
        }
        for (key, view) in views { view.isHidden = key != destination }
        if destination != .settings { musicDestination = destination }
        updateNavigation()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    private func updateNavigation() {
        saveShortcutButton.isEnabled = selected != .settings
        let remote = musicDestination == .browse
        let showFilter = !remote || remoteController?.showsSidebarFilter == true
        filterHeight.constant = showFilter ? 28 : 0
        collectionLabel.isHidden = !showFilter
        collectionLabelHeight.constant = showFilter ? 16 : 0
        collectionLabel.stringValue = remote ? "Collection" : "Saved Music"
        for (destination, filter) in filters {
            filter.isHidden = !showFilter || destination != musicDestination
        }
        sourcePicker.removeAllItems()
        sourcePicker.menu?.autoenablesItems = false
        sourcePicker.addItem(withTitle: "My Library")
        sourcePicker.lastItem?.image = NSImage(systemSymbolName: "books.vertical", accessibilityDescription: nil)
        let sources = remoteController?.sidebarSources ?? JellyfinSourceStore.all().map { ($0.displayName, $0.id.uuidString) }
        for (title, id) in sources {
            let connected = remoteController?.isSidebarSourceConnected(id) == true
            sourcePicker.menu?.addItem(NSMenuItem(title: connected ? title : "\(title) · Disconnected", action: nil, keyEquivalent: ""))
            sourcePicker.lastItem?.isEnabled = true
            sourcePicker.lastItem?.representedObject = id
            sourcePicker.lastItem?.image = JellyfinBrandIcon.image
        }
        if sources.isEmpty {
            sourcePicker.addItem(withTitle: "Remote Server · Disconnected")
            sourcePicker.lastItem?.image = JellyfinBrandIcon.image
            sourcePicker.lastItem?.isEnabled = false
        }
        if remote {
            let index = sourcePicker.itemArray.firstIndex { ($0.representedObject as? String) == remoteController?.sidebarSourceID && $0.representedObject != nil }
            sourcePicker.selectItem(at: index ?? 1)
        } else { sourcePicker.selectItem(at: 0) }
        let connected = remoteController?.sidebarSourceID.map { remoteController?.isSidebarSourceConnected($0) == true } ?? false
        connectionButton.isHidden = !remote
        connectionButton.isEnabled = remoteController?.sidebarSourceID != nil
        connectionButton.image = NSImage(systemSymbolName: connected ? "checkmark.circle.fill" : "bolt.horizontal.circle", accessibilityDescription: nil)
        connectionButton.contentTintColor = connected ? .systemGreen : .secondaryLabelColor
        connectionButton.toolTip = connected ? "Connected · Click to disconnect" : "Disconnected · Click to connect"
        connectionButton.setAccessibilityLabel(connected ? "Disconnect server" : "Connect server")
        let category = remote ? remoteController?.navigationCategory ?? 0 : libraryController?.navigationCategory ?? 0
        for button in categoryButtons {
            let active = selected == .settings ? button.tag == 5 : button.tag == category
            button.state = active ? .on : .off
            button.layer?.backgroundColor = active ? NSColor.unemphasizedSelectedContentBackgroundColor.cgColor : NSColor.clear.cgColor
            button.isHidden = button.tag == 4 && !remote
            button.isEnabled = button.tag != 3 || remote
            button.toolTip = button.tag == 3 && !remote ? "Choose a remote source to browse its playlists." : nil
        }
    }

    private func rebuildShortcuts() {
        for view in shortcutList.arrangedSubviews { shortcutList.removeArrangedSubview(view); view.removeFromSuperview() }
        if shortcuts.isEmpty {
            let label = NSTextField(wrappingLabelWithString: "Save a view with +")
            label.font = .systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            shortcutList.addArrangedSubview(label)
        }
        for (index, shortcut) in shortcuts.enumerated() {
            let button = NSButton(title: shortcut.name, target: self, action: #selector(openShortcut(_:)))
            button.cell = SidebarNavigationCell(textCell: shortcut.name)
            button.target = self
            button.action = #selector(openShortcut(_:))
            button.tag = index
            button.image = NSImage(systemSymbolName: "bookmark", accessibilityDescription: nil)
            button.isBordered = false
            button.font = .systemFont(ofSize: 14, weight: .medium)
            button.toolTip = shortcut.name
            button.translatesAutoresizingMaskIntoConstraints = false
            shortcutList.addArrangedSubview(button)
            button.widthAnchor.constraint(equalTo: shortcutList.widthAnchor).isActive = true
            button.heightAnchor.constraint(equalToConstant: 36).isActive = true
            let menu = NSMenu()
            for (title, action, direction) in [("Rename…", #selector(renameShortcut(_:)), 0),
                                                ("Move Up", #selector(moveShortcut(_:)), -1),
                                                ("Move Down", #selector(moveShortcut(_:)), 1),
                                                ("Remove Shortcut", #selector(removeShortcut(_:)), 0)] {
                let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
                item.target = self
                item.representedObject = shortcut.id.uuidString
                item.tag = direction
                menu.addItem(item)
            }
            button.menu = menu
        }
    }

    private func persistShortcuts() {
        do { try shortcutStore.save(shortcuts); rebuildShortcuts() }
        catch { showShortcutError("Could not save shortcuts. Please try again.") }
    }

    private func showShortcutError(_ message: String) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = message
        alert.beginSheetModal(for: window)
    }

    @objc private func toggleShortcuts() {
        shortcutScroll.isHidden.toggle()
        shortcutHeading.title = shortcutScroll.isHidden ? "▸ Shortcuts" : "▾ Shortcuts"
    }

    private func askShortcutName(_ initial: String, completion: @escaping (String) -> Void) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "Name this shortcut"
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(string: initial)
        field.frame = NSRect(x: 0, y: 0, width: 300, height: 24)
        alert.accessoryView = field
        alert.beginSheetModal(for: window) { response in
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if response == .alertFirstButtonReturn, !name.isEmpty { completion(name) }
        }
        alert.window.makeFirstResponder(field)
    }

    @objc private func saveCurrentView() {
        guard selected != .settings,
              var shortcut = musicDestination == .browse ? remoteController?.captureShortcut() : libraryController?.captureShortcut() else { return }
        askShortcutName(shortcut.name) { [weak self] name in
            shortcut.name = name
            self?.shortcuts.append(shortcut)
            self?.persistShortcuts()
        }
    }

    @objc private func openShortcut(_ sender: NSButton) {
        guard shortcuts.indices.contains(sender.tag) else { return }
        let shortcut = shortcuts[sender.tag]
        if let id = shortcut.sourceID, JellyfinSourceStore.source(id: id) == nil {
            showShortcutError("This shortcut’s server is no longer configured. Choose another source and save a new shortcut.")
            return
        }
        let destination: Destination = shortcut.remote ? .browse : .library
        if selected != destination { onSelect(destination) }
        if shortcut.remote { remoteController?.restoreShortcut(shortcut) }
        else { libraryController?.restoreShortcut(shortcut) }
    }

    private func shortcutIndex(_ item: NSMenuItem) -> Int? {
        shortcuts.firstIndex { $0.id.uuidString == item.representedObject as? String }
    }
    @objc private func renameShortcut(_ item: NSMenuItem) {
        guard let index = shortcutIndex(item) else { return }
        let id = shortcuts[index].id
        askShortcutName(shortcuts[index].name) { [weak self] name in
            guard let self, let index = self.shortcuts.firstIndex(where: { $0.id == id }) else { return }
            self.shortcuts[index].name = name
            self.persistShortcuts()
        }
    }
    @objc private func removeShortcut(_ item: NSMenuItem) {
        guard let index = shortcutIndex(item) else { return }
        shortcuts.remove(at: index)
        persistShortcuts()
    }
    @objc private func moveShortcut(_ item: NSMenuItem) {
        guard let index = shortcutIndex(item), shortcuts.indices.contains(index + item.tag) else { return }
        shortcuts.swapAt(index, index + item.tag)
        persistShortcuts()
    }

    @objc private func toggleConnection() {
        remoteController?.connectSelectedServer()
    }

    @objc private func sourceChanged() {
        let local = sourcePicker.indexOfSelectedItem == 0
        let id = sourcePicker.selectedItem?.representedObject as? String
        let category = musicDestination == .browse ? remoteController?.navigationCategory ?? 0 : libraryController?.navigationCategory ?? 0
        if selected != (local ? .library : .browse) { onSelect(local ? .library : .browse) }
        if !local, let id { remoteController?.selectSidebarSource(id) }
        if category < 3 {
            if local, let mode = LibraryViewMode(rawValue: category) { libraryController?.runView(mode) }
            else if !local { remoteController?.selectNavigationCategory(category) }
        }
        updateNavigation()
    }

    @objc private func navigate(_ sender: NSButton) {
        if sender.tag == 5 { onSelect(.settings); return }
        if selected == .settings { onSelect(musicDestination) }
        if musicDestination == .browse {
            remoteController?.selectNavigationCategory(sender.tag)
        } else if let mode = LibraryViewMode(rawValue: sender.tag) {
            libraryController?.runView(mode)
        }
        updateNavigation()
    }

}

private final class SidebarNavigationCell: NSButtonCell {
    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        // Symbol widths vary; reserve the same column for every icon and title.
        let iconColumn = NSRect(x: cellFrame.minX + 12, y: cellFrame.midY - 9,
                                width: 18, height: 18)
        if let image {
            let size = image.size
            let scale = min(iconColumn.width / max(size.width, 1),
                            iconColumn.height / max(size.height, 1))
            let rect = NSRect(x: iconColumn.midX - size.width * scale / 2,
                              y: iconColumn.midY - size.height * scale / 2,
                              width: size.width * scale, height: size.height * scale)
            drawImage(image, withFrame: rect, in: controlView)
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let text = NSAttributedString(string: title, attributes: [
            .paragraphStyle: paragraph,
            .font: font ?? NSFont.systemFont(ofSize: 14, weight: .medium),
            .foregroundColor: isEnabled ? NSColor.labelColor : NSColor.disabledControlTextColor
        ])
        let height = text.size().height
        let rect = NSRect(x: cellFrame.minX + 38, y: cellFrame.midY - height / 2,
                          width: max(0, cellFrame.width - 50), height: height)
        drawTitle(text, withFrame: rect, in: controlView)
    }
}

private final class ShortcutDocumentStack: NSStackView {
    override var isFlipped: Bool { true }
}
