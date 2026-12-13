import AppKit
import QuartzCore
import UniformTypeIdentifiers
import AVFoundation

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let defaultSkin: Skin = DefaultSkin()
    private lazy var skin: Skin = defaultSkin
    private let controller = PlayerController()
    private let dock = DockController()

    private var cursorController: CursorController!

    private var mainWindow: SkinWindow!
    private var eqWindow: SkinWindow!
    private var playlistWindow: SkinWindow!
    /// The playlist window's non-shaded height (may differ from the default
    /// once the user has resized it); used to restore height when un-shading.
    private var playlistFullHeight: CGFloat = Layout.playlistDefaultHeight

    private var mainView: MainPlayerView!
    private var eqView: EQView!
    private var playlistView: PlaylistView!
    private var visSettings = VisSettingsStore.load()
    private var scrollSpeed = PlaylistScrollStore.load()
    private let settingsMenuItem = NSMenuItem()
    private var alwaysOnTop = AlwaysOnTopStore.isEnabled
    private var alwaysOnTopMenuItem: NSMenuItem?
    private var doubleSize = DoubleSizeStore.isEnabled
    private var doubleSizeMenuItem: NSMenuItem?
    private var displayScale: CGFloat { doubleSize ? 2 : 1 }

    private var libraryDatabase: LibraryDatabase?
    private var libraryScanner: LibraryScanner?
    private let downloadCoordinator = JellyfinDownloadCoordinator()
    private var musicWorkspace: MusicWorkspaceWindowController?
    private var libraryBrowser: LibraryBrowserWindowController?
    private var remoteBrowser: JellyfinRemoteBrowserWindowController?
    private var keyMonitor: Any?
    private var systemMediaControls: SystemMediaControls?
    private var libraryFolders: LibraryFoldersController?
    private var settingsWindow: SettingsWindowController?
    // Dormant — kept for Task 7 retirement. Not instantiated by this path.
    private var libraryProvider: LibraryProvider?
    private var searchService: SearchService?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppLog.startSession("0.1.0")
        if ProcessInfo.processInfo.environment["GLOWBOBBIN_DOUBLE_PREVIEW"] == "1" {
            doubleSize = true
        }
        buildMenu()
        buildWindows()
        applyWindowLevels()
        wireCallbacks()
        configureSystemMediaControls()
        controller.engine.visSettings = visSettings   // apply persisted falloff
        playlistView?.scrollSpeed = scrollSpeed

        // Show the windows first so the dock's visibility-aware stacking sees
        // them, then position and apply any persisted shade state.
        [playlistWindow, eqWindow, mainWindow].forEach { $0?.orderFront(nil) }
        mainWindow.makeKeyAndOrderFront(nil)
        positionWindows()
        restoreShadeState()
        NSApp.activate(ignoringOtherApps: true)

        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
            object: nil, queue: .main) { [weak self] _ in self?.cursorController?.appResignedActive() }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
            object: nil, queue: .main) { [weak self] _ in self?.cursorController?.appBecameActive() }

        // App-wide media keys (classic Winamp set). Handled by handleGlobalKey,
        // which skips text fields (and tables, for the letter/arrow keys).
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            (self?.handleGlobalKey(event) ?? false) ? nil : event
        }

        let env = ProcessInfo.processInfo.environment
        if let address = env["GLOWBOBBIN_JELLYFIN_DNS_PROBE"],
           let url = JellyfinConnectionUI.parseServerURL(address) {
            Task {
                do {
                    _ = try await JellyfinClient(source: JellyfinSource(serverURL: url)).serverIdentity()
                    print("Jellyfin hostname probe: reachable")
                } catch {
                    print("Jellyfin hostname probe: \(error)")
                }
                NSApp.terminate(nil)
            }
        }
        if let server = env["GLOWBOBBIN_JELLYFIN_SERVER"],
           let itemID = env["GLOWBOBBIN_JELLYFIN_ITEM"],
           let secretFile = env["GLOWBOBBIN_JELLYFIN_SECRET_FILE"],
           let serverURL = URL(string: server) {
            let source = JellyfinSource(serverURL: serverURL,
                deviceID: env["GLOWBOBBIN_JELLYFIN_DEVICE_ID"] ?? UUID().uuidString)
            let client = JellyfinClient(source: source)
            Task { [weak self] in
                do {
                    let secret = try String(contentsOfFile: secretFile, encoding: .utf8)
                    let account = try await client.finishQuickConnect(secret: secret)
                    var connected = source
                    connected.userID = account.user.id
                    connected.serverID = try? await client.serverIdentity()
                    try JellyfinTokenStore.save(account.accessToken,
                                                sourceID: connected.id, userID: account.user.id)
                    try JellyfinSourceStore.save(connected)
                    try? FileManager.default.removeItem(atPath: secretFile)
                    let sourceID = connected.id
                    await MainActor.run {
                        let track = Track(reference: .jellyfin(sourceID: sourceID,
                                                                 itemID: itemID))
                        self?.controller.add([track], play: true)
                    }
                } catch {
                    AppLog.write("jellyfin", "Quick Connect spike failed")
                }
            }
        } else if let itemID = env["GLOWBOBBIN_JELLYFIN_ITEM"],
                  let source = JellyfinSourceStore.all().last {
            let track = Track(reference: .jellyfin(sourceID: source.id, itemID: itemID))
            controller.add([track], play: true)
        }
        if let skinPath = env["GLOWBOBBIN_SKIN"] {
            loadSkin(from: URL(fileURLWithPath: skinPath), remember: false, showErrors: false)
        } else {
            restoreSavedSkin()
        }
        if let code = env["GLOWBOBBIN_QUICK_CONNECT_PREVIEW"] {
            DispatchQueue.main.async { JellyfinConnectionUI.previewQuickConnect(code: code) }
        }
        if let dir = env["GLOWBOBBIN_RENDER"] {
            if let load = env["GLOWBOBBIN_LOAD"] {
                controller.importURLs([URL(fileURLWithPath: load)], replace: true,
                                      loadSynchronously: true)
            }
            if let seek = env["GLOWBOBBIN_SEEK"], let f = Double(seek) {
                controller.seek(toFraction: f)
            }
            if let eqPreview = env["GLOWBOBBIN_EQ_PREVIEW"] {
                let vals = eqPreview.split(separator: ",").compactMap { Double($0) }
                for (i, v) in vals.enumerated() where i < 10 { controller.setBandGain(i, dB: v) }
            }
            if env["GLOWBOBBIN_VIS_PREVIEW"] != nil {
                controller.engine.debugFeedTones([120, 300, 800, 1500, 3000, 6000, 11000])
            }
            if let previewMode = env["GLOWBOBBIN_VIS_MODE"],
               let mode = VisualizationMode(rawValue: previewMode) {
                var preview = controller.engine.visSettings
                preview.mode = mode
                controller.engine.visSettings = preview
            }
            if env["GLOWBOBBIN_TIME_REMAINING"] == "1" {
                mainView.timeDisplayMode = .remaining
            }
            if let slider = env["GLOWBOBBIN_SLIDER_PREVIEW"] {
                mainView.debugPreviewSlider(slider)
            }
            if let clutter = env["GLOWBOBBIN_CLUTTER_PREVIEW"] {
                mainView.debugPreviewClutter(clutter)
            }
            if let sample = env["GLOWBOBBIN_SAMPLE"] {
                let names = ["Aphex Twin - Xtal", "Boards of Canada - Roygbiv", "Massive Attack - Teardrop"]
                // GLOWBOBBIN_SAMPLE=<n> pads out to n tracks so long-list UI
                // (scrollbar) can be rendered; any other value gives the 3.
                let count = max(names.count, Int(sample) ?? names.count)
                let tracks = (0..<count).map { i -> Track in
                    let title = i < names.count ? names[i] : "\(names[i % names.count]) \(i + 1)"
                    return Track(url: URL(fileURLWithPath: "/tmp/\(title).mp3"), title: title)
                }
                controller.playlist.replace(with: tracks)
            }
            // Park the playlist scroll position, e.g. GLOWBOBBIN_SCROLL=12.
            if let scroll = env["GLOWBOBBIN_SCROLL"], let row = Double(scroll) {
                playlistView.debugPreviewScroll(CGFloat(row))
            }
            if env["GLOWBOBBIN_SHADE"] != nil {
                applyShade(.main, shaded: true, restack: false)
                applyShade(.equalizer, shaded: true, restack: false)
                applyShade(.playlist, shaded: true, restack: false)
            }
            // Drag-to-reorder preview: select rows and park the drop indicator
            // at an insertion point, e.g. GLOWBOBBIN_DROP_PREVIEW="0,1@3".
            if let drop = env["GLOWBOBBIN_DROP_PREVIEW"] {
                playlistView.debugPreviewDrop(drop)
            }
            // Skinned bottom-bar menu preview, e.g. GLOWBOBBIN_MENU_PREVIEW="rem@1".
            if let menu = env["GLOWBOBBIN_MENU_PREVIEW"] {
                playlistView.debugPreviewMenu(menu)
            }
            DispatchQueue.main.async { self.renderWindows(to: dir) }
        }

        if env["GLOWBOBBIN_MAIN_MENU_PREVIEW"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self.makeMainContextMenu().popUp(positioning: nil,
                                                 at: NSPoint(x: 138, y: 58), in: self.mainView)
            }
        }

        // Preview hook: open the library browser on launch so it can be
        // screen-captured. Optional GLOWBOBBIN_SEARCH_QUERY pre-filters.
        if env["GLOWBOBBIN_OPEN_SEARCH"] != nil {
            openLibrarySearch()
            if let query = env["GLOWBOBBIN_SEARCH_QUERY"] {
                libraryBrowser?.runFilter(query)
            }
            if let source = env["GLOWBOBBIN_LIBRARY_SOURCE"] {
                libraryBrowser?.runSource(source)
            }
            if let requestedView = env["GLOWBOBBIN_LIBRARY_VIEW"],
               let view = LibraryViewMode(rawValue: ["songs", "artists", "albums"]
                   .firstIndex(of: requestedView) ?? -1) {
                libraryBrowser?.runView(view, artist: env["GLOWBOBBIN_LIBRARY_ARTIST"],
                                        album: env["GLOWBOBBIN_LIBRARY_ALBUM"])
            }
            if let output = env["GLOWBOBBIN_LIBRARY_RENDER"],
               let view = musicWorkspace?.window?.contentView {
                let delay = Double(env["GLOWBOBBIN_LIBRARY_RENDER_DELAY"] ?? "") ?? 1.5
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    view.wantsLayer = true
                    view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
                    view.layoutSubtreeIfNeeded()
                    if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                        view.cacheDisplay(in: view.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(
                            to: URL(fileURLWithPath: output))
                    }
                    NSApp.terminate(nil)
                }
            }
        }
        if env["GLOWBOBBIN_OPEN_REMOTE"] != nil {
            menuViewRemoteServers()
            if let width = env["GLOWBOBBIN_REMOTE_WIDTH"].flatMap(Double.init),
               let window = musicWorkspace?.window {
                let height = env["GLOWBOBBIN_REMOTE_HEIGHT"].flatMap(Double.init) ?? window.contentLayoutRect.height
                window.setContentSize(NSSize(width: max(660, width), height: max(440, height)))
            }
            if let output = env["GLOWBOBBIN_REMOTE_RENDER"],
               let view = musicWorkspace?.window?.contentView {
                let delay = Double(env["GLOWBOBBIN_REMOTE_RENDER_DELAY"] ?? "1.5") ?? 1.5
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    view.wantsLayer = true
                    view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
                    view.layoutSubtreeIfNeeded()
                    if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                        view.cacheDisplay(in: view.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(
                            to: URL(fileURLWithPath: output))
                    }
                    NSApp.terminate(nil)
                }
            }
        }
        if env["GLOWBOBBIN_OPEN_SETTINGS"] != nil {
            openSettings()
            if let tab = env["GLOWBOBBIN_SETTINGS_TAB"] {
                settingsWindow?.runTab(tab)
            }
            if let output = env["GLOWBOBBIN_SETTINGS_RENDER"],
               let view = musicWorkspace?.window?.contentView {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    view.wantsLayer = true
                    view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
                    view.layoutSubtreeIfNeeded()
                    if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                        view.cacheDisplay(in: view.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(
                            to: URL(fileURLWithPath: output))
                    }
                    NSApp.terminate(nil)
                }
            }
        }

        // QA hook: exercise the saved account against the real server without
        // printing the access token or any authenticated URL.
        if env["GLOWBOBBIN_JELLYFIN_DOWNLOAD_PROBE"] != nil {
            Task {
                defer { NSApp.terminate(nil) }
                guard let source = JellyfinSourceStore.all().last, let user = source.userID,
                      let snapshot = JellyfinCatalogCache().load(source: source, userID: user),
                      let item = snapshot.items.filter({ ($0.runTimeTicks ?? 0) > 0 })
                        .min(by: { ($0.runTimeTicks ?? 0) < ($1.runTimeTicks ?? 0) }),
                      let token = try? JellyfinTokenStore.load(sourceID: source.id, userID: user) else {
                    print("Jellyfin download probe: no saved account/catalog")
                    return
                }
                let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("glowbobbin-download-probe-\(UUID().uuidString)")
                defer { try? FileManager.default.removeItem(at: scratch) }
                do {
                    let store = JellyfinDownloads(directory: scratch)
                    let ref = TrackReference.jellyfin(sourceID: source.id, itemID: item.id)
                    var request = try JellyfinClient(source: source).downloadRequest(itemID: item.id, token: token)
                    request.timeoutInterval = 45
                    try await Task.detached(priority: .utility) {
                        try await store.download(reference: ref, request: request, container: item.container,
                            title: item.name, artist: item.artists?.first,
                            duration: item.runTimeTicks.map { Double($0) / 10_000_000 })
                    }.value
                    guard let url = store.localURL(for: ref) else { throw JellyfinError.invalidResponse }
                    let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    print("Jellyfin download probe: original validated locally (\(bytes) bytes)")
                    try store.remove(ref)
                    print("Jellyfin download probe: removal \(store.localURL(for: ref) == nil ? "verified" : "failed")")
                } catch { print("Jellyfin download probe: download failed") }
            }
        }
        if env["GLOWBOBBIN_JELLYFIN_CATALOG_PROBE"] != nil {
            Task {
                defer { NSApp.terminate(nil) }
                guard let source = JellyfinSourceStore.all().last,
                      let userID = source.userID,
                      let token = try? JellyfinTokenStore.load(sourceID: source.id, userID: userID) else {
                    print("Jellyfin catalog probe: no saved account")
                    return
                }
                do {
                    let client = JellyfinClient(source: source)
                    let libraries = try await client.musicLibraries(userID: userID, token: token)
                    print("Jellyfin catalog probe: \(libraries.count) music libraries")
                    if let first = libraries.first {
                        let items = try await client.audioCatalog(
                            libraryID: first.id, userID: userID, token: token)
                        print("Jellyfin catalog probe: \(items.count) audio items in first library")
                        let scratch = FileManager.default.temporaryDirectory
                            .appendingPathComponent("glowbobbin-jellyfin-probe-\(UUID().uuidString).sqlite")
                        defer {
                            for suffix in ["", "-wal", "-shm"] {
                                try? FileManager.default.removeItem(atPath: scratch.path + suffix)
                            }
                        }
                        if let replica = LibraryDatabase(path: scratch.path) {
                            replica.updateRemoteLibraries(sourceID: source.id, libraries: [first])
                            replica.setRemoteLibraryEnabled(sourceID: source.id,
                                                            libraryID: first.id, enabled: true)
                            let saved = replica.replaceRemoteLibrary(
                                sourceID: source.id, libraryID: first.id, items: items)
                            print("Jellyfin catalog probe: replica \(saved ? replica.count() : -1) tracks")
                            let imported = replica.saveRemoteItems(sourceID: source.id, items: items)
                            print("Jellyfin catalog probe: explicit add \(imported ? replica.count() : -1) tracks")
                        }
                    }
                } catch {
                    print("Jellyfin catalog probe: request failed")
                }
            }
        }
        if let term = env["GLOWBOBBIN_JELLYFIN_SEARCH_PROBE"] {
            Task {
                defer { NSApp.terminate(nil) }
                guard let source = JellyfinSourceStore.all().last,
                      let userID = source.userID,
                      let token = try? JellyfinTokenStore.load(sourceID: source.id, userID: userID) else {
                    print("Jellyfin search probe: no saved account")
                    return
                }
                do {
                    let found = try await JellyfinClient(source: source).searchAudio(
                        term, userID: userID, token: token)
                    print("Jellyfin search probe: \(found.count) audio results")
                } catch {
                    print("Jellyfin search probe: request failed")
                }
            }
        }
        if let term = env["GLOWBOBBIN_JELLYFIN_MUSIC_SEARCH_PROBE"] {
            Task {
                defer { NSApp.terminate(nil) }
                guard let source = JellyfinSourceStore.all().last,
                      let userID = source.userID,
                      let token = try? JellyfinTokenStore.load(sourceID: source.id, userID: userID) else {
                    print("Jellyfin music search probe: no saved account")
                    return
                }
                do {
                    let client = JellyfinClient(source: source)
                    guard let library = try await client.musicLibraries(userID: userID, token: token).first else {
                        print("Jellyfin music search probe: no music libraries")
                        return
                    }
                    let found = try await client.searchMusic(term, userID: userID,
                        token: token, parentID: library.id)
                    let kinds = Dictionary(grouping: found, by: { $0.kind ?? "unknown" })
                        .mapValues(\.count)
                    print("Jellyfin music search probe: \(found.count) results, types \(kinds)")
                } catch {
                    print("Jellyfin music search probe: request failed")
                }
            }
        }
        if env["GLOWBOBBIN_JELLYFIN_BROWSE_PROBE"] != nil {
            Task {
                defer { NSApp.terminate(nil) }
                guard let source = JellyfinSourceStore.all().last,
                      let userID = source.userID,
                      let token = try? JellyfinTokenStore.load(sourceID: source.id, userID: userID) else {
                    print("Jellyfin browse probe: no saved account")
                    return
                }
                do {
                    let client = JellyfinClient(source: source)
                    let libraries = try await client.musicLibraries(userID: userID, token: token)
                    print("Jellyfin browse probe: \(libraries.count) music libraries")
                    if let first = libraries.first {
                        let children = try await client.browseChildren(parentID: first.id,
                            userID: userID, token: token)
                        let kinds = Dictionary(grouping: children) { $0.kind ?? "unknown" }
                            .mapValues(\.count)
                        print("Jellyfin browse probe: \(children.count) root items \(kinds)")
                        for kind in ["Folder", "MusicArtist", "MusicAlbum"] {
                            if let container = children.first(where: { $0.kind == kind }) {
                                let nested = try await client.browseChildren(parentID: container.id,
                                    userID: userID, token: token)
                                print("Jellyfin browse probe: \(kind) has \(nested.count) children")
                                if kind == "MusicArtist" {
                                    let audio = try await client.audioCatalog(libraryID: container.id,
                                        userID: userID, token: token)
                                    print("Jellyfin browse probe: artist contains \(audio.count) audio items")
                                }
                            }
                        }
                    }
                } catch {
                    print("Jellyfin browse probe: request failed")
                }
            }
        }
        if env["GLOWBOBBIN_JELLYFIN_PLAYLIST_PROBE"] != nil {
            Task {
                defer { NSApp.terminate(nil) }
                guard let source = JellyfinSourceStore.all().last,
                      let userID = source.userID,
                      let token = try? JellyfinTokenStore.load(sourceID: source.id, userID: userID) else {
                    print("Jellyfin playlist probe: no saved account")
                    return
                }
                do {
                    let client = JellyfinClient(source: source)
                    let playlists = try await client.playlists(userID: userID, token: token)
                    print("Jellyfin playlist probe: \(playlists.count) playlists")
                    if let first = playlists.first {
                        let entries = try await client.playlistEntries(
                            playlistID: first.id, userID: userID, token: token)
                        print("Jellyfin playlist probe: \(entries.count) entries in first playlist")
                    }
                } catch {
                    print("Jellyfin playlist probe: request failed")
                }
            }
        }
    }

    /// Debug helper: render each window's content view to a PNG then quit.
    private func renderWindows(to directory: String) {
        let targets: [(NSView, String)] = [
            (mainView, "main.png"), (eqView, "equalizer.png"), (playlistView, "playlist.png")
        ]
        for (view, name) in targets {
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            if let data = rep.representation(using: .png, properties: [:]) {
                try? data.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
            }
        }
        NSApp.terminate(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Finder "Open With", double-click, and drops on the Dock icon all arrive
    /// here. Skins are applied; everything else is imported and played.
    func application(_ sender: NSApplication, open urls: [URL]) {
        let skinExts = ["wsz", "wal"]
        let skins = urls.filter { skinExts.contains($0.pathExtension.lowercased()) }
        let media = urls.filter { !skinExts.contains($0.pathExtension.lowercased()) }
        for skin in skins { _ = loadSkin(from: skin) }
        guard !media.isEmpty else { return }
        // Append and play the first new track — opening a file must never
        // discard the playlist the user already built.
        let tracks = PlaylistImporter.tracks(from: media)
        AppLog.write("open", "opened \(media.count) item(s) -> \(tracks.count) track(s)")
        controller.add(tracks, play: true)
    }

    // MARK: Window construction

    private func buildWindows() {
        mainWindow = SkinWindow(size: Layout.mainSize, displayScale: displayScale)
        mainView = MainPlayerView(frame: NSRect(origin: .zero, size: mainWindow.frame.size))
        mainView.skin = skin
        mainView.controller = controller
        mainView.dock = dock
        mainWindow.contentView = mainView
        mainView.setBoundsSize(Layout.mainSize)
        mainWindow.delegate = self

        eqWindow = SkinWindow(size: Layout.eqSize, displayScale: displayScale)
        eqView = EQView(frame: NSRect(origin: .zero, size: eqWindow.frame.size))
        eqView.skin = skin
        eqView.controller = controller
        eqView.dock = dock
        eqWindow.contentView = eqView
        eqView.setBoundsSize(Layout.eqSize)
        eqWindow.delegate = self

        let playlistSize = CGSize(width: Layout.playlistWidth, height: Layout.playlistDefaultHeight)
        playlistWindow = SkinWindow(size: playlistSize, displayScale: displayScale)
        playlistView = PlaylistView(frame: NSRect(origin: .zero, size: playlistWindow.frame.size))
        playlistView.skin = skin
        playlistView.controller = controller
        playlistView.dock = dock
        playlistWindow.contentView = playlistView
        playlistView.setBoundsSize(playlistSize)
        playlistView.displayScale = displayScale
        playlistWindow.delegate = self

        if let saved = PlaylistSizeStore.loadSize(forSkin: currentSkinKey) {
            let size = PlaylistGeometry.snappedSize(width: saved.width, height: saved.height)
            playlistWindow.setLogicalSize(size)
            playlistFullHeight = size.height
        }

        dock.setWindows([mainWindow, eqWindow, playlistWindow])
        dock.displayScale = displayScale

        cursorController = CursorController(
            now: { CACurrentMediaTime() },
            setCursor: { $0.set() },
            schedule: { delay, work in
                let timer = Timer(timeInterval: max(delay, 1.0 / 120.0), repeats: false) { _ in work() }
                RunLoop.main.add(timer, forMode: .common)
            })
        cursorController.skin = skin
        for (v, kind) in [(mainView, WindowKind.main), (eqView, .equalizer), (playlistView, .playlist)] as [(SkinDragView, WindowKind)] {
            v.cursorController = cursorController
            v.cursorWindowKind = kind
        }
    }

    private var currentSkinKey: String {
        PlaylistSkinKey.key(forSkinURL: SkinStore.loadPath().map { URL(fileURLWithPath: $0) })
    }

    private func positionWindows() {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let stackHeight = mainWindow.frame.height + eqWindow.frame.height + playlistWindow.frame.height
        let x = screen.midX - mainWindow.frame.width / 2
        let topY = screen.midY + stackHeight / 2
        mainWindow.setFrameOrigin(CGPoint(x: x, y: topY - mainWindow.frame.height))
        dock.stackAll()
    }

    private func applyWindowLevel(to window: NSWindow?) {
        window?.level = alwaysOnTop ? .floating : .normal
    }

    private func applyWindowLevels() {
        [mainWindow, eqWindow, playlistWindow, musicWorkspace?.window, libraryBrowser?.window,
         remoteBrowser?.window, libraryFolders?.window, settingsWindow?.window]
            .forEach(applyWindowLevel(to:))
    }

    @objc private func menuToggleAlwaysOnTop() {
        alwaysOnTop.toggle()
        AlwaysOnTopStore.isEnabled = alwaysOnTop
        applyWindowLevels()
        alwaysOnTopMenuItem?.state = alwaysOnTop ? .on : .off
        mainView?.needsDisplay = true
        dock.stackAll()
    }

    @objc private func menuToggleDoubleSize() {
        doubleSize.toggle()
        DoubleSizeStore.isEnabled = doubleSize
        for window in [mainWindow, eqWindow, playlistWindow] as [SkinWindow] {
            let logicalSize = window.contentView?.bounds.size ?? .zero
            window.displayScale = displayScale
            window.setLogicalSize(logicalSize)
        }
        playlistView.displayScale = displayScale
        dock.displayScale = displayScale
        dock.restackDocked()
        doubleSizeMenuItem?.state = doubleSize ? .on : .off
        mainView.needsDisplay = true
        cursorController?.shadeChanged()
    }

    // MARK: Companion windows

    /// Hide a companion (EQ/playlist) window, then re-stack the remaining
    /// visible windows and refresh the main window's toggle buttons.
    private func closeCompanion(_ window: NSWindow?) {
        window?.orderOut(nil)
        dock.stackAll()
        mainView?.needsDisplay = true
    }

    // MARK: Window shade

    private enum ShadeWindow { case main, equalizer, playlist }

    private func restoreShadeState() {
        let d = UserDefaults.standard
        if d.bool(forKey: "glowbobbin.shade.main") { applyShade(.main, shaded: true, restack: false) }
        if d.bool(forKey: "glowbobbin.shade.equalizer") { applyShade(.equalizer, shaded: true, restack: false) }
        if d.bool(forKey: "glowbobbin.shade.playlist") { applyShade(.playlist, shaded: true, restack: false) }
        dock.stackAll()
    }

    private func toggleShade(_ which: ShadeWindow) {
        let current: Bool
        switch which {
        case .main: current = mainView.shaded
        case .equalizer: current = eqView.shaded
        case .playlist: current = playlistView.shaded
        }
        applyShade(which, shaded: !current, restack: true)
        UserDefaults.standard.set(!current, forKey: shadeKey(which))
    }

    private func shadeKey(_ which: ShadeWindow) -> String {
        switch which {
        case .main: return "glowbobbin.shade.main"
        case .equalizer: return "glowbobbin.shade.equalizer"
        case .playlist: return "glowbobbin.shade.playlist"
        }
    }

    private func applyShade(_ which: ShadeWindow, shaded: Bool, restack: Bool) {
        let window: NSWindow
        let fullHeight: CGFloat
        switch which {
        case .main:
            mainView.shaded = shaded; window = mainWindow; fullHeight = Layout.mainSize.height
        case .equalizer:
            eqView.shaded = shaded; window = eqWindow; fullHeight = Layout.eqSize.height
        case .playlist:
            playlistView.shaded = shaded; window = playlistWindow; fullHeight = playlistFullHeight
        }
        let newHeight = shaded ? Layout.shadeHeight : fullHeight
        switch which {
        case .main:
            applyRegion(to: mainView, window: mainWindow,
                        section: shaded ? .windowShade : .normal)
        case .equalizer:
            applyRegion(to: eqView, window: eqWindow,
                        section: shaded ? .equalizerWS : .equalizer)
        case .playlist:
            break
        }
        if let skinWindow = window as? SkinWindow {
            skinWindow.setLogicalSize(CGSize(width: skinWindow.contentView?.bounds.width ?? Layout.mainSize.width,
                                             height: newHeight))
        }
        window.contentView?.needsDisplay = true
        if restack { dock.stackAll() }
        cursorController?.shadeChanged()
    }

    // MARK: Callbacks

    private func wireCallbacks() {
        controller.onUpdate = { [weak self] in
            self?.mainView.needsDisplay = true
            self?.playlistView.needsDisplay = true
            self?.eqView.needsDisplay = true
            self?.syncSystemMediaControls()
        }

        mainView.onEject = { [weak self] in self?.openFiles(replace: true, autoplay: true) }
        mainView.onMinimize = { [weak self] in self?.mainWindow.miniaturize(nil) }
        mainView.onToggleEqualizer = { [weak self] in self?.toggleEqualizer() }
        mainView.onTogglePlaylist = { [weak self] in self?.togglePlaylist() }
        mainView.onCycleVisualization = { [weak self] in
            guard let self else { return }
            self.visSettings.mode = self.visSettings.mode.next
            self.applySettings()
        }
        mainView.makeContextMenu = { [weak self] in self?.makeMainContextMenu() ?? NSMenu() }
        mainView.makeVisualizationMenu = { [weak self] in self?.makeVisualizationMenu() ?? NSMenu() }
        mainView.onToggleAlwaysOnTop = { [weak self] in self?.menuToggleAlwaysOnTop() }
        mainView.isAlwaysOnTop = { [weak self] in self?.alwaysOnTop ?? false }
        mainView.onToggleDoubleSize = { [weak self] in self?.menuToggleDoubleSize() }
        mainView.isDoubleSize = { [weak self] in self?.doubleSize ?? false }
        mainView.onShowTrackInfo = { [weak self] in self?.showCurrentTrackInfo() }
        mainView.isEqualizerVisible = { [weak self] in self?.eqWindow.isVisible ?? false }
        mainView.isPlaylistVisible = { [weak self] in self?.playlistWindow.isVisible ?? false }
        mainView.onToggleShade = { [weak self] in self?.toggleShade(.main) }
        eqView.onToggleShade = { [weak self] in self?.toggleShade(.equalizer) }
        playlistView.onToggleShade = { [weak self] in self?.toggleShade(.playlist) }

        playlistView.onPlayIndex = { [weak self] index in self?.controller.playIndex(index) }
        playlistView.onDropURLs = { [weak self] urls in self?.controller.importURLs(urls, replace: false) }
        playlistView.onLibraryTracksDropped = { [weak self] dragged in
            let tracks = dragged.compactMap(\.track)
            if !tracks.isEmpty { self?.controller.add(tracks, play: false) }
        }
        playlistView.onAddDir = { [weak self] in self?.openFolder() }
        playlistView.onAddFiles = { [weak self] in self?.openFiles(replace: false, autoplay: false) }
        playlistView.onEject = { [weak self] in self?.openFiles(replace: true, autoplay: true) }
        playlistView.onSaveList = { [weak self] in self?.savePlaylist() }
        playlistView.onLoadList = { [weak self] in self?.loadPlaylist() }
        playlistView.onClose = { [weak self] in self?.closeCompanion(self?.playlistWindow) }
        playlistView.onResizeEnd = { [weak self] in
            guard let self else { return }
            let size = self.playlistView.bounds.size
            self.playlistFullHeight = size.height
            PlaylistSizeStore.saveSize(size, forSkin: self.currentSkinKey)
        }
        eqView.onClose = { [weak self] in self?.closeCompanion(self?.eqWindow) }

        for view in [mainView, eqView, playlistView] as [SkinDragView] {
            view.onSkinDropped = { [weak self] url in self?.loadSkin(from: url) }
        }
    }

    private func configureSystemMediaControls() {
        systemMediaControls = SystemMediaControls(
            previous: { [weak self] in self?.controller.previous() },
            play: { [weak self] in self?.controller.play() },
            pause: { [weak self] in self?.controller.pause() },
            togglePlayPause: { [weak self] in self?.controller.togglePlayPause() },
            next: { [weak self] in self?.controller.next() })
        syncSystemMediaControls()
    }

    private func syncSystemMediaControls() {
        systemMediaControls?.update(
            track: controller.playlist.currentTrack,
            elapsed: controller.currentTime,
            duration: controller.duration,
            isPlaying: controller.isPlaying)
    }

    // MARK: Skins

    private func applySkin(_ newSkin: Skin, skinKey: String) {
        skin = newSkin
        mainView.skin = newSkin
        eqView.skin = newSkin
        playlistView.skin = newSkin
        [mainView, eqView, playlistView].forEach { $0?.needsDisplay = true }
        applyPlaylistSize(forSkin: skinKey)
        if mainWindow != nil { applyRegions() }
        cursorController?.skin = newSkin
        cursorController?.skinChanged()
        libraryBrowser?.applyColors(newSkin.playlistColors)
    }

    /// Resize the playlist window to `skin`'s remembered size (or the default),
    /// keeping it docked. No-op until the windows exist (initial build).
    private func applyPlaylistSize(forSkin skinKey: String) {
        guard playlistWindow != nil else { return }
        let target = PlaylistSizeStore.loadSize(forSkin: skinKey)
            ?? CGSize(width: Layout.playlistWidth, height: Layout.playlistDefaultHeight)
        let size = PlaylistGeometry.snappedSize(width: target.width, height: target.height)
        playlistWindow.setLogicalSize(CGSize(width: size.width,
            height: playlistView.shaded ? Layout.shadeHeight : size.height))
        playlistFullHeight = size.height
        dock.stackAll()
    }

    /// Set (or clear) a window's non-rectangular clip from the current skin,
    /// redraw, and refresh its shaped drop-shadow.
    private func applyRegion(to view: SkinDragView, window: NSWindow, section: RegionSection) {
        if let polys = skin.regionPolygons(section) {
            view.regionClipPath = RegionPath.path(from: polys)
        } else {
            view.regionClipPath = nil
        }
        view.needsDisplay = true
        window.invalidateShadow()
    }

    /// Re-apply main + EQ region clips for the current skin and shade state.
    private func applyRegions() {
        applyRegion(to: mainView, window: mainWindow,
                    section: mainView.shaded ? .windowShade : .normal)
        applyRegion(to: eqView, window: eqWindow,
                    section: eqView.shaded ? .equalizerWS : .equalizer)
    }

    @discardableResult
    private func loadSkin(from url: URL, remember: Bool = true, showErrors: Bool = true) -> Bool {
        guard let data = try? Data(contentsOf: url) else {
            if showErrors { presentSkinError(url.lastPathComponent) }
            return false
        }
        let name = url.deletingPathExtension().lastPathComponent
        guard let wsz = WSZSkin(wszData: data, name: name) else {
            if showErrors { presentSkinError(url.lastPathComponent) }
            return false
        }
        let cachedURL = remember && SkinStore.cacheLoadedSkins
            ? (SkinStore.cache(data: data, originalURL: url) ?? url) : url
        applySkin(wsz, skinKey: PlaylistSkinKey.key(forSkinURL: url))
        if remember { SkinStore.savePath(cachedURL.path) }
        return true
    }

    /// Reload the last-used skin on launch, silently falling back to the
    /// default if the file is missing or no longer a valid skin.
    private func restoreSavedSkin() {
        guard let path = SkinStore.loadPath() else { return }
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path),
              loadSkin(from: url, remember: true, showErrors: false) else {
            SkinStore.clear()
            // The saved skin is gone → we're on the coded default now; make the
            // playlist size match the default skin's remembered size too.
            applyPlaylistSize(forSkin: "default")
            return
        }
    }

    private func presentSkinError(_ file: String) {
        let alert = NSAlert()
        alert.messageText = "Couldn't load skin"
        alert.informativeText = "\(file) is not a readable .wsz Winamp skin."
        alert.alertStyle = .warning
        alert.runModal()
    }

    @objc private func menuLoadSkin() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        if let wsz = UTType(filenameExtension: "wsz") { panel.allowedContentTypes = [wsz, .zip] }
        try? FileManager.default.createDirectory(at: SkinStore.cacheDirectory,
                                                  withIntermediateDirectories: true)
        panel.directoryURL = SkinStore.cacheDirectory
        panel.begin { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            self.loadSkin(from: url)
        }
    }

    @objc private func menuResetSkin() {
        applySkin(defaultSkin, skinKey: "default")
        SkinStore.clear()
    }


    // MARK: File loading

    private func audioContentTypes() -> [UTType] {
        var types: [UTType] = [.audio, .mpeg4Audio, .wav, .aiff, .mp3]
        for ext in ["m3u", "m3u8", "pls", "flac", "opus", "ogg"] {
            if let type = UTType(filenameExtension: ext) { types.append(type) }
        }
        return types
    }

    private func openFiles(replace: Bool, autoplay: Bool) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = audioContentTypes()
        panel.begin { [weak self] response in
            guard let self, response == .OK, !panel.urls.isEmpty else { return }
            self.controller.importURLs(panel.urls, replace: replace)
            // A full replace rebuilds the track list, invalidating every
            // selected row index — clear the view selection (mirrors loadPlaylist).
            if replace { self.playlistView.clearSelection() }
            if autoplay { self.controller.play() }
        }
    }

    private func openFolder() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.begin { [weak self] response in
            guard let self, response == .OK, !panel.urls.isEmpty else { return }
            self.controller.importURLs(panel.urls, replace: false)
        }
    }

    private func savePlaylist() {
        let panel = NSSavePanel()
        // UTType(filenameExtension:) is failable; "pls" in particular is not a
        // registered system type, so compactMap + fall back rather than force-
        // unwrap (a `!` here crashes on the happy path).
        let types = ["m3u8", "m3u"].compactMap { UTType(filenameExtension: $0) }
        panel.allowedContentTypes = types.isEmpty ? [.plainText] : types
        panel.nameFieldStringValue = "playlist.m3u8"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? PlaylistWriter.write(controller.playlist.tracks, to: url)
    }

    private func loadPlaylist() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        let types = ["m3u", "m3u8", "pls"].compactMap { UTType(filenameExtension: $0) }
        panel.allowedContentTypes = types.isEmpty ? [.plainText, .data] : types
        guard panel.runModal() == .OK, let url = panel.url else { return }
        controller.importURLs([url], replace: true)
        // Load List replaces the whole list, invalidating every selected index.
        playlistView.clearSelection()
    }

    // MARK: Window delegate

    func windowDidBecomeKey(_ notification: Notification) {
        // Raise the WHOLE docked group forward with the focused one, not just the
        // companions — clicking a companion must also bring the main window on
        // top (Winamp behaviour). The key window is raised last so it stays on
        // top when windows overlap. Guard on isVisible so a just-closed window
        // isn't re-shown.
        if let key = notification.object as? NSWindow {
            let group = [mainWindow, eqWindow, playlistWindow].compactMap { $0 }
            for window in WindowGroupOrder.raiseSequence(group: group, visible: { $0.isVisible }, key: key) {
                window.order(.above, relativeTo: 0)
            }
        }
        refreshAll()
    }

    func windowDidResignKey(_ notification: Notification) { refreshAll() }

    private func refreshAll() {
        mainView?.needsDisplay = true
        eqView?.needsDisplay = true
        playlistView?.needsDisplay = true
    }

    // MARK: Menu / actions

    @objc private func toggleEqualizer() {
        if eqWindow.isVisible { eqWindow.orderOut(nil) }
        else { eqWindow.orderFront(nil) }
        dock.stackAll()
        mainView?.needsDisplay = true
    }

    @objc private func togglePlaylist() {
        if playlistWindow.isVisible { playlistWindow.orderOut(nil) }
        else { playlistWindow.orderFront(nil) }
        dock.stackAll()
        mainView?.needsDisplay = true
    }

    @objc private func menuOpenFiles() { openFiles(replace: true, autoplay: false) }
    @objc private func menuOpenFolder() { openFolder() }
    @objc private func menuConnectJellyfin() {
        JellyfinConnectionUI.connect { [weak self] source in
            self?.menuViewRemoteServers()
            self?.remoteBrowser?.refreshSources(select: source.id)
            self?.remoteBrowser?.connectSelectedServer()
        }
    }

    @objc private func menuViewRemoteServers() {
        guard let db = makeLibraryDatabase() else { return }
        if remoteBrowser == nil {
            remoteBrowser = JellyfinRemoteBrowserWindowController(
                database: db,
                initialSourceID: libraryBrowser?.activeJellyfinSourceID,
                onConnect: { [weak self] in self?.menuConnectJellyfin() },
                onAdded: { [weak self] sourceID in
                    self?.libraryBrowser?.reload()
                },
                onPlay: { [weak self] rows in
                    guard let self else { return }
                    self.controller.add(self.tracks(from: rows), play: true)
                },
                onPlayNext: { [weak self] rows in
                    guard let self else { return }
                    self.controller.playNext(self.tracks(from: rows))
                },
                onQueue: { [weak self] rows in
                    guard let self else { return }
                    self.controller.add(self.tracks(from: rows), play: false)
                },
                onPlayItem: { [weak self] source in self?.playJellyfinItem(from: source) },
                onSignOut: { [weak self] source in self?.signOutJellyfin(source) })
            applyWindowLevel(to: remoteBrowser?.window)
            remoteBrowser?.window?.center()
        }
        remoteBrowser?.onSourceNamesChanged = { [weak self] in self?.libraryBrowser?.reload() }
        remoteBrowser?.onManageServer = { [weak self] in
            self?.openSettings()
            self?.settingsWindow?.runTab("Remote Servers")
        }
        remoteBrowser?.onDownload = { [weak self] rows in self?.downloadCoordinator.download(rows) }
        remoteBrowser?.onRemoveDownload = { [weak self] rows in self?.downloadCoordinator.remove(rows) }
        remoteBrowser?.downloadState = { [weak self] rows in self?.downloadCoordinator.state(for: rows) ?? "" }
        _ = remoteBrowser?.serverManagementView
        showMusicWorkspace(.browse, controller: remoteBrowser!)
        remoteBrowser?.presentationWindow = musicWorkspace?.window
        remoteBrowser?.refreshCatalogIfNeeded()
    }

    @objc private func toggleRemoteServers() {
        if let window = musicWorkspace?.window, window.isVisible, musicWorkspace?.selected == .browse {
            window.orderOut(nil)
        } else {
            menuViewRemoteServers()
        }
    }

    private func playJellyfinItem(from source: JellyfinSource) {
        guard let itemID = JellyfinConnectionUI.askForItemID() else { return }
        let track = Track(reference: .jellyfin(sourceID: source.id, itemID: itemID))
        controller.add([track], play: true)
    }

    private func signOutJellyfin(_ source: JellyfinSource) {
        do {
            try JellyfinSourceStore.delete(id: source.id)
            makeLibraryDatabase()?.deleteRemoteSource(source.id)
            libraryBrowser?.reload()
            remoteBrowser?.refreshSources()
        }
        catch { JellyfinConnectionUI.showError("Could not delete the Jellyfin token from Keychain.") }
    }
    @objc private func menuPlayPause() { controller.togglePlayPause() }
    @objc private func menuStop() { controller.stop() }
    @objc private func menuNext() { controller.next() }
    @objc private func menuPrev() { controller.previous() }
    @objc private func menuToggleEQ() { controller.toggleEQ() }
    @objc private func menuToggleAuto() { controller.toggleAuto() }
    @objc private func menuResetEQ() { controller.resetEQ() }

    // MARK: Global media keys (classic Winamp set)

    /// Returns true if the key was handled (so the monitor consumes it).
    private func handleGlobalKey(_ event: NSEvent) -> Bool {
        // Never intercept modified keys — let the menu's ⌘-shortcuts through.
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }

        // F7/F8/F9 = previous/play-pause/next. Handle these before checking the
        // focused control so playback keys keep working while searching tables.
        if let command = MediaKeyCommand(keyCode: event.keyCode) {
            switch command {
            case .previous: controller.previous()
            case .togglePlayPause: controller.togglePlayPause()
            case .next: controller.next()
            }
            return true
        }

        let responder = NSApp.keyWindow?.firstResponder
        // Typing in a text field (Library filter/search): hands off entirely.
        if responder is NSText { return false }

        // Space = play/pause everywhere (text fields excluded above).
        if event.keyCode == 49 { controller.togglePlayPause(); return true }

        // Letters/arrows drive the player — but not while a table is focused, so
        // the Library keeps its own type-select + arrow navigation. When the
        // Library isn't the focus, these control playback.
        if responder is NSTableView { return false }

        switch event.keyCode {
        case 123: seekBy(-5); return true                                      // ← rewind 5s
        case 124: seekBy(5);  return true                                      // → forward 5s
        default: break
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "z": controller.previous();        return true
        case "x": controller.play();            return true
        case "c": controller.togglePlayPause(); return true
        case "v": controller.stop();            return true
        case "b": controller.next();            return true
        case "r": controller.toggleRepeat();    return true
        case "s": controller.toggleShuffle();   return true
        case "l": openFiles(replace: false, autoplay: false); return true
        default:  return false
        }
    }

    private func seekBy(_ seconds: Double) {
        guard controller.duration > 0 else { return }
        let target = (controller.currentTime + seconds) / controller.duration
        controller.seek(toFraction: max(0, min(1, target)))
    }

    /// Local path for the Library index, in Application Support (never a share).
    private func libraryDatabaseURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("GlowBobbin", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("library.sqlite")
    }

    private func makeLibraryDatabase() -> LibraryDatabase? {
        if let db = libraryDatabase { return db }
        let newDB = LibraryDatabase(path: libraryDatabaseURL().path)
        libraryDatabase = newDB
        return newDB
    }

    private func showMusicWorkspace(_ destination: MusicWorkspaceWindowController.Destination,
                                    controller: NSWindowController) {
        if musicWorkspace == nil {
            musicWorkspace = MusicWorkspaceWindowController { [weak self] destination in
                guard let self else { return }
                switch destination {
                case .library:
                    if self.musicWorkspace?.selected != .library || self.musicWorkspace?.window?.isVisible != true {
                        self.openLibrarySearch()
                    }
                case .browse: self.menuViewRemoteServers()
                case .settings: self.openSettings()
                }
            }
            downloadCoordinator.onChange = { [weak self] in
                guard let self else { return }
                self.musicWorkspace?.setDownloadStatus(self.downloadCoordinator.status)
                self.libraryBrowser?.refreshDownloads()
                self.remoteBrowser?.refreshDownloads()
            }
            applyWindowLevel(to: musicWorkspace?.window)
        }
        musicWorkspace?.install(controller, at: destination)
        musicWorkspace?.show(destination)
    }

    @objc private func openLibrarySearch() {
        // Toggle: hide if already visible (matches the EQ / Playlist shortcuts).
        if let win = musicWorkspace?.window, win.isVisible, musicWorkspace?.selected == .library {
            win.orderOut(nil)
            return
        }
        if libraryBrowser == nil {
            guard let db = makeLibraryDatabase() else { return }
            let scanner: LibraryScanner
            if let existing = libraryScanner {
                scanner = existing
            } else {
                scanner = LibraryScanner(database: db)
                libraryScanner = scanner
            }
            libraryBrowser = LibraryBrowserWindowController(
                database: db,
                scanner: scanner,
                colors: skin.playlistColors,
                onAdd: { [weak self] rows, play in self?.addLibraryRows(rows, play: play) },
                onPlayNext: { [weak self] rows in self?.playLibraryRowsNext(rows) },
                onManageFolders: { [weak self] in self?.editLibraryFolders() },
                onViewRemoteServers: { [weak self] in self?.menuViewRemoteServers() })
            applyWindowLevel(to: libraryBrowser?.window)
            if let preview = ProcessInfo.processInfo.environment["GLOWBOBBIN_SCAN_PREVIEW"] {
                libraryBrowser?.previewScanStatus(preview)
            }
            libraryBrowser?.reload()
        }
        libraryBrowser?.onDownload = { [weak self] rows in self?.downloadCoordinator.download(rows) }
        libraryBrowser?.onRemoveDownload = { [weak self] rows in self?.downloadCoordinator.remove(rows) }
        libraryBrowser?.downloadState = { [weak self] rows in self?.downloadCoordinator.state(for: rows) ?? "" }
        showMusicWorkspace(.library, controller: libraryBrowser!)
    }

    @objc private func openSettings() {
        guard let db = makeLibraryDatabase() else { return }
        if libraryScanner == nil { libraryScanner = LibraryScanner(database: db) }
        guard let scanner = libraryScanner else { return }
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(
                scanner: scanner,
                visSettings: visSettings,
                scrollSpeed: scrollSpeed,
                onGeneralChange: { [weak self] vis, speed in
                    self?.visSettings = vis
                    self?.scrollSpeed = speed
                    self?.applySettings()
                },
                onLibraryChange: { [weak self] in self?.libraryBrowser?.reload() })
            applyWindowLevel(to: settingsWindow?.window)
        }
        if remoteBrowser == nil { menuViewRemoteServers() }
        if let remoteBrowser { settingsWindow?.installServerManagement(remoteBrowser.serverManagementView) }
        settingsWindow?.onRemoveAllDownloads = { [weak self] in self?.downloadCoordinator.removeAll() }
        settingsWindow?.prepareForPresentation()
        showMusicWorkspace(.settings, controller: settingsWindow!)
        settingsWindow?.presentationWindow = musicWorkspace?.window
        remoteBrowser?.presentationWindow = musicWorkspace?.window
    }

    /// Build playlist `Track`s from Library rows (shared by add / play-next).
    private func tracks(from rows: [LibraryRow]) -> [Track] {
        rows.map { row in
            let t: Track
            if let reference = row.remoteReference {
                t = Track(reference: reference)
            } else {
                t = Track(url: URL(fileURLWithPath: row.path))
            }
            if let title = row.title, !title.isEmpty {
                let artist = row.artist ?? ""
                t.explicitTitle = artist.isEmpty ? title : "\(artist) - \(title)"
            }
            t.taggedArtist = row.artist
            t.taggedTitle = row.title
            t.duration = row.duration
            return t
        }
    }

    private func addLibraryRows(_ rows: [LibraryRow], play: Bool) {
        controller.add(tracks(from: rows), play: play)
    }

    private func playLibraryRowsNext(_ rows: [LibraryRow]) {
        controller.playNext(tracks(from: rows))
    }

    private func editLibraryFolders() {
        guard let db = libraryDatabase, let scanner = libraryScanner else { return }
        if libraryFolders == nil {
            libraryFolders = LibraryFoldersController(
                database: db,
                scanner: scanner,
                onChange: { [weak self] in self?.libraryBrowser?.reload() })
            applyWindowLevel(to: libraryFolders?.window)
        }
        libraryFolders?.showWindow(nil)
    }

    private func buildMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About GlowBobbin", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(settingsMenuItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit GlowBobbin", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let fileItem = NSMenuItem()
        mainMenu.addItem(fileItem)
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "Open Files\u{2026}", action: #selector(menuOpenFiles), keyEquivalent: "o").target = self
        let folderItem = fileMenu.addItem(withTitle: "Open Folder\u{2026}", action: #selector(menuOpenFolder), keyEquivalent: "O")
        folderItem.target = self
        folderItem.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Load Skin\u{2026}", action: #selector(menuLoadSkin), keyEquivalent: "l").target = self
        // Keep Reset Skin out of the Library shortcut (⌘⇧L).
        fileMenu.addItem(withTitle: "Reset Skin", action: #selector(menuResetSkin), keyEquivalent: "").target = self
        fileItem.submenu = fileMenu

        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        let playbackItem = NSMenuItem()
        mainMenu.addItem(playbackItem)
        let playbackMenu = NSMenu(title: "Playback")
        playbackMenu.addItem(withTitle: "Play / Pause", action: #selector(menuPlayPause), keyEquivalent: "p").target = self
        playbackMenu.addItem(withTitle: "Stop", action: #selector(menuStop), keyEquivalent: ".").target = self
        playbackMenu.addItem(withTitle: "Next", action: #selector(menuNext), keyEquivalent: "]").target = self
        playbackMenu.addItem(withTitle: "Previous", action: #selector(menuPrev), keyEquivalent: "[").target = self
        playbackMenu.addItem(.separator())
        playbackMenu.addItem(withTitle: "Equalizer On/Off", action: #selector(menuToggleEQ), keyEquivalent: "").target = self
        playbackMenu.addItem(withTitle: "Equalizer Auto Preamp", action: #selector(menuToggleAuto), keyEquivalent: "").target = self
        playbackMenu.addItem(withTitle: "Reset Equalizer", action: #selector(menuResetEQ), keyEquivalent: "").target = self
        playbackItem.submenu = playbackMenu

        let viewItem = NSMenuItem()
        mainMenu.addItem(viewItem)
        let viewMenu = NSMenu(title: "Windows")
        viewMenu.addItem(withTitle: "Equalizer", action: #selector(toggleEqualizer), keyEquivalent: "g").target = self
        viewMenu.addItem(withTitle: "Playlist", action: #selector(togglePlaylist), keyEquivalent: "e").target = self
        let libraryItem = viewMenu.addItem(withTitle: "Library\u{2026}",
                                           action: #selector(openLibrarySearch), keyEquivalent: "l")
        libraryItem.target = self
        libraryItem.keyEquivalentModifierMask = [.command, .shift]
        let remoteItem = viewMenu.addItem(withTitle: "Remote Servers\u{2026}",
                                          action: #selector(toggleRemoteServers), keyEquivalent: "r")
        remoteItem.target = self
        remoteItem.keyEquivalentModifierMask = [.command, .shift]
        viewMenu.addItem(.separator())
        let topItem = viewMenu.addItem(withTitle: "Always on Top",
            action: #selector(menuToggleAlwaysOnTop), keyEquivalent: "a")
        topItem.target = self
        topItem.keyEquivalentModifierMask = [.control]
        topItem.state = alwaysOnTop ? .on : .off
        alwaysOnTopMenuItem = topItem
        let doubleItem = viewMenu.addItem(withTitle: "Double Size",
            action: #selector(menuToggleDoubleSize), keyEquivalent: "d")
        doubleItem.target = self
        doubleItem.keyEquivalentModifierMask = [.control]
        doubleItem.state = doubleSize ? .on : .off
        doubleSizeMenuItem = doubleItem
        viewItem.submenu = viewMenu

        settingsMenuItem.title = "Settings…"
        settingsMenuItem.action = #selector(openSettings)
        settingsMenuItem.target = self
        settingsMenuItem.keyEquivalent = ","
        settingsMenuItem.keyEquivalentModifierMask = [.command]

        NSApp.mainMenu = mainMenu
    }

    private func makeMainContextMenu() -> NSMenu {
        let menu = NSMenu(title: "GlowBobbin")
        func item(_ title: String, _ action: @escaping () -> Void) -> ClosureMenuItem {
            ClosureMenuItem(title: title, handler: action)
        }
        menu.addItem(item("Open Files…") { [weak self] in self?.menuOpenFiles() })
        menu.addItem(item("Open Folder…") { [weak self] in self?.menuOpenFolder() })
        menu.addItem(.separator())
        menu.addItem(item(controller.isPlaying ? "Pause" : "Play") { [weak self] in self?.menuPlayPause() })
        menu.addItem(item("Stop") { [weak self] in self?.menuStop() })
        menu.addItem(item("Previous") { [weak self] in self?.menuPrev() })
        menu.addItem(item("Next") { [weak self] in self?.menuNext() })
        let shuffle = item("Shuffle") { [weak self] in self?.controller.toggleShuffle() }
        shuffle.state = controller.shuffle ? .on : .off
        menu.addItem(shuffle)
        let repeatItem = item("Repeat") { [weak self] in self?.controller.toggleRepeat() }
        repeatItem.state = controller.repeatAll ? .on : .off
        menu.addItem(repeatItem)
        menu.addItem(.separator())

        let visualization = NSMenuItem(title: "Visualization", action: nil, keyEquivalent: "")
        visualization.submenu = makeVisualizationMenu()
        menu.addItem(visualization)
        menu.addItem(item("Settings…") { [weak self] in self?.openSettings() })
        menu.addItem(item("Load Skin…") { [weak self] in self?.menuLoadSkin() })
        menu.addItem(item("Reset Skin") { [weak self] in self?.menuResetSkin() })
        menu.addItem(.separator())

        let equalizer = item("Equalizer") { [weak self] in self?.toggleEqualizer() }
        equalizer.state = eqWindow.isVisible ? .on : .off
        menu.addItem(equalizer)
        let playlist = item("Playlist") { [weak self] in self?.togglePlaylist() }
        playlist.state = playlistWindow.isVisible ? .on : .off
        menu.addItem(playlist)
        menu.addItem(item("Library…") { [weak self] in self?.openLibrarySearch() })
        menu.addItem(item("Remote Servers…") { [weak self] in self?.toggleRemoteServers() })
        let topItem = item("Always on Top") { [weak self] in self?.menuToggleAlwaysOnTop() }
        topItem.state = alwaysOnTop ? .on : .off
        menu.addItem(topItem)
        let doubleItem = item("Double Size") { [weak self] in self?.menuToggleDoubleSize() }
        doubleItem.state = doubleSize ? .on : .off
        menu.addItem(doubleItem)
        menu.addItem(.separator())
        menu.addItem(item("About GlowBobbin") { NSApp.orderFrontStandardAboutPanel(nil) })
        menu.addItem(item("Quit GlowBobbin") { NSApp.terminate(nil) })
        return menu
    }

    private func makeVisualizationMenu() -> NSMenu {
        let menu = NSMenu(title: "Visualization")
        for mode in VisualizationMode.allCases {
            let choice = ClosureMenuItem(title: mode.label) { [weak self] in
                self?.visSettings.mode = mode
                self?.applySettings()
            }
            choice.state = visSettings.mode == mode ? .on : .off
            menu.addItem(choice)
        }
        return menu
    }

    private func showCurrentTrackInfo() {
        let alert = NSAlert()
        guard let track = controller.playlist.currentTrack else {
            alert.messageText = "No track loaded"
            alert.informativeText = "Play or select a track to see its information."
            alert.runModal()
            return
        }
        alert.messageText = track.displayTitle
        var details: [String] = []
        switch track.reference {
        case .file(let url): details.append("File: \(url.path)")
        case .jellyfin(let sourceID, let itemID):
            let server = JellyfinSourceStore.source(id: sourceID)?.displayName ?? "Jellyfin"
            details.append("Server: \(server)")
            details.append("Jellyfin item: \(itemID)")
        }
        if let duration = track.duration ?? (controller.duration > 0 ? controller.duration : nil) {
            details.append("Duration: \(TimeDisplayMode.elapsed.text(elapsed: duration, duration: duration))")
        }
        if controller.bitrateKbps > 0 { details.append("Bitrate: \(controller.bitrateKbps) kbps") }
        if controller.sampleRateKHz > 0 { details.append("Sample rate: \(controller.sampleRateKHz) kHz") }
        alert.informativeText = details.joined(separator: "\n")
        alert.runModal()
    }

    // MARK: Visualization settings

    /// Rebuilt on every change so the checkmarks reflect the current state.
    private func buildSettingsMenu() -> NSMenu {
        let menu = NSMenu(title: "Settings")

        // Visualization
        let visItem = NSMenuItem(title: "Visualization", action: nil, keyEquivalent: "")
        let vis = NSMenu(title: "Visualization")
        func speedSubmenu(_ title: String, current: FalloffSpeed,
                          apply: @escaping (FalloffSpeed) -> Void) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: title)
            for speed in FalloffSpeed.allCases {
                let entry = ClosureMenuItem(title: speed.label) { [weak self] in
                    apply(speed)
                    self?.applySettings()
                }
                entry.state = speed == current ? .on : .off
                submenu.addItem(entry)
            }
            item.submenu = submenu
            vis.addItem(item)
        }
        speedSubmenu("Analyzer Falloff", current: visSettings.barFalloff) { [weak self] in
            self?.visSettings.barFalloff = $0
        }
        speedSubmenu("Peak Falloff", current: visSettings.peakFalloff) { [weak self] in
            self?.visSettings.peakFalloff = $0
        }
        vis.addItem(.separator())
        let peaks = ClosureMenuItem(title: "Show Peaks") { [weak self] in
            self?.visSettings.showPeaks.toggle()
            self?.applySettings()
        }
        peaks.state = visSettings.showPeaks ? .on : .off
        vis.addItem(peaks)
        visItem.submenu = vis
        menu.addItem(visItem)

        // Playlist
        let plItem = NSMenuItem(title: "Playlist", action: nil, keyEquivalent: "")
        let pl = NSMenu(title: "Playlist")
        let scrollItem = NSMenuItem(title: "Scroll Speed", action: nil, keyEquivalent: "")
        let scroll = NSMenu(title: "Scroll Speed")
        for speed in PlaylistScrollSpeed.allCases {
            let entry = ClosureMenuItem(title: speed.label) { [weak self] in
                self?.scrollSpeed = speed
                self?.applySettings()
            }
            entry.state = speed == scrollSpeed ? .on : .off
            scroll.addItem(entry)
        }
        scrollItem.submenu = scroll
        pl.addItem(scrollItem)
        plItem.submenu = pl
        menu.addItem(plItem)

        // Library
        let libItem = NSMenuItem(title: "Library", action: nil, keyEquivalent: "")
        let lib = NSMenu(title: "Library")
        let fetch = ClosureMenuItem(title: "Fetch Album Art on Import") { [weak self] in
            LibrarySettingsStore.fetchArtworkOnline.toggle()
            self?.applySettings()
        }
        fetch.state = LibrarySettingsStore.fetchArtworkOnline ? .on : .off
        fetch.toolTip = "Looks missing covers up on the Cover Art Archive. "
            + "Sends artist and album names to a third-party service."
        lib.addItem(fetch)

        let saveArt = ClosureMenuItem(title: "Save Fetched Art to Album Folder") { [weak self] in
            LibrarySettingsStore.saveArtworkToFolder.toggle()
            self?.applySettings()
        }
        saveArt.state = LibrarySettingsStore.saveArtworkToFolder ? .on : .off
        saveArt.toolTip = "Writes cover.jpg into the album folder so other players "
            + "see it too. Never overwrites an existing cover."
        lib.addItem(saveArt)
        let saveEmbedded = ClosureMenuItem(title: "Save Embedded Art to Album Folder") { [weak self] in
            LibrarySettingsStore.saveEmbeddedArtworkToFolder.toggle()
            self?.applySettings()
        }
        saveEmbedded.state = LibrarySettingsStore.saveEmbeddedArtworkToFolder ? .on : .off
        saveEmbedded.toolTip = "Saves embedded JPEG/PNG covers as cover.jpg or cover.png when loading artwork. "
            + "Never replaces an existing folder image. Applies to newly loaded artwork."
        lib.addItem(saveEmbedded)
        libItem.submenu = lib
        menu.addItem(libItem)

        let skinsItem = NSMenuItem(title: "Skins", action: nil, keyEquivalent: "")
        let skins = NSMenu(title: "Skins")
        let cacheSkins = ClosureMenuItem(title: "Cache Loaded Skins") { [weak self] in
            SkinStore.cacheLoadedSkins.toggle()
            self?.applySettings()
        }
        cacheSkins.state = SkinStore.cacheLoadedSkins ? .on : .off
        cacheSkins.toolTip = "Keep a copy of every loaded skin in Application Support."
        skins.addItem(cacheSkins)
        skinsItem.submenu = skins
        menu.addItem(skinsItem)

        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: "Show Log\u{2026}") {
            NSWorkspace.shared.activateFileViewerSelecting([AppLog.fileURL])
        })
        menu.addItem(ClosureMenuItem(title: "Clear Log") { AppLog.clear() })

        return menu
    }

    private func applySettings() {
        controller.engine.visSettings = visSettings
        VisSettingsStore.save(visSettings)
        settingsWindow?.syncVisualizationMode(visSettings.mode)
        PlaylistScrollStore.save(scrollSpeed)
        playlistView?.scrollSpeed = scrollSpeed
        mainView?.needsDisplay = true
    }
}
