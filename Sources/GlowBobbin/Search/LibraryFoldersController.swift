import AppKit

final class LibraryFoldersController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    private let database: LibraryDatabase
    private let scanner: LibraryScanner
    private let onChange: () -> Void

    private var roots: [URL] = []
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()

    init(database: LibraryDatabase, scanner: LibraryScanner, onChange: @escaping () -> Void) {
        self.database = database
        self.scanner = scanner
        self.onChange = onChange
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 320),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: false)
        win.title = "Library Folders"
        win.center()
        win.setFrameAutosaveName("GlowBobbinLibraryFoldersWindow")
        super.init(window: win)
        buildUI()
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: - UI

    private func buildUI() {
        guard let contentView = window?.contentView else { return }

        // Columns
        let colPath = NSTableColumn(identifier: .init("path"))
        colPath.title = "Folder"; colPath.minWidth = 240; colPath.width = 300
        let colTracks = NSTableColumn(identifier: .init("tracks"))
        colTracks.title = "Tracks"; colTracks.width = 60; colTracks.maxWidth = 80
        let colStatus = NSTableColumn(identifier: .init("status"))
        colStatus.title = "Status"; colStatus.width = 80

        tableView.addTableColumn(colPath)
        tableView.addTableColumn(colTracks)
        tableView.addTableColumn(colStatus)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.allowsEmptySelection = true
        tableView.allowsMultipleSelection = false

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.autoresizingMask = [.width, .height]
        scrollView.frame = NSRect(x: 0, y: 40, width: contentView.bounds.width, height: contentView.bounds.height - 40)
        contentView.addSubview(scrollView)

        // Buttons
        let addBtn = NSButton(title: "Add Folder…", target: self, action: #selector(addFolder))
        addBtn.bezelStyle = .rounded
        let removeBtn = NSButton(title: "Remove", target: self, action: #selector(removeFolder))
        removeBtn.bezelStyle = .rounded
        let rescanBtn = NSButton(title: "Rescan", target: self, action: #selector(rescanFolders))
        rescanBtn.bezelStyle = .rounded

        addBtn.frame = NSRect(x: 8, y: 8, width: 120, height: 24)
        removeBtn.frame = NSRect(x: 136, y: 8, width: 90, height: 24)
        rescanBtn.frame = NSRect(x: 234, y: 8, width: 90, height: 24)

        contentView.addSubview(addBtn)
        contentView.addSubview(removeBtn)
        contentView.addSubview(rescanBtn)
    }

    override func showWindow(_ sender: Any?) {
        reloadRoots()
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(sender)
    }

    private func reloadRoots() {
        roots = LibrarySettingsStore.roots()
        tableView.reloadData()
    }

    // MARK: - Actions

    @objc private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose folders to add to your Library."
        panel.beginSheetModal(for: window!) { [weak self] response in
            guard response == .OK, let self else { return }
            for url in panel.urls { LibrarySettingsStore.addRoot(url) }
            self.scanner.scan(roots: LibrarySettingsStore.roots())
            self.reloadRoots()
            self.onChange()
        }
    }

    @objc private func removeFolder() {
        let row = tableView.selectedRow
        guard row >= 0, row < roots.count else { return }
        let url = roots[row]

        let alert = NSAlert()
        alert.messageText = "Remove \"\(url.lastPathComponent)\" from Library?"
        alert.informativeText = "All indexed tracks under this folder will be removed from the library. Files on disk are not affected."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window!) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            LibrarySettingsStore.removeRoot(url)
            self.database.deleteRows(underRoot: url.path)
            self.reloadRoots()
            self.onChange()
        }
    }

    @objc private func rescanFolders() {
        scanner.rescan(roots: LibrarySettingsStore.roots())
    }

    // MARK: - NSTableViewDataSource

    func numberOfRows(in tableView: NSTableView) -> Int { roots.count }

    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        guard row < roots.count else { return nil }
        let url = roots[row]
        switch tableColumn?.identifier.rawValue {
        case "path":   return url.path
        case "tracks": return database.count(underRoot: url.path)
        case "status":
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            return (exists && isDir.boolValue) ? "Mounted" : "Offline"
        default: return nil
        }
    }
}
