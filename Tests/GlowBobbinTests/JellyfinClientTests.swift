import XCTest
import AppKit
@testable import GlowBobbin

final class JellyfinClientTests: XCTestCase {
    func testNicknamePersistsWithoutChangingSourceIdentity() throws {
        let suite = "JellyfinNicknameTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let previous = JellyfinSourceStore.defaults
        JellyfinSourceStore.defaults = defaults
        defer {
            JellyfinSourceStore.defaults = previous
            defaults.removePersistentDomain(forName: suite)
        }
        var source = JellyfinSource(serverURL: URL(string: "http://nas.example:8096")!, userID: "user")
        try JellyfinSourceStore.save(source)
        source.nickname = "  Home Music  "
        try JellyfinSourceStore.save(source)
        let saved = try XCTUnwrap(JellyfinSourceStore.source(id: source.id))
        XCTAssertEqual(saved.displayName, "Home Music")
        XCTAssertEqual(saved.serverURL, source.serverURL)
        XCTAssertEqual(saved.userID, "user")
        XCTAssertEqual(JellyfinSourceStore.all().count, 1)
        source.nickname = "  "
        XCTAssertEqual(source.displayName, "nas.example:8096")
    }

    func testSourcesSavedBeforeNicknamesStillDecode() throws {
        let source = JellyfinSource(serverURL: URL(string: "http://nas.example:8096")!)
        let data = try JSONEncoder().encode(source)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "nickname")
        let oldData = try JSONSerialization.data(withJSONObject: object)
        let restored = try JSONDecoder().decode(JellyfinSource.self, from: oldData)
        XCTAssertEqual(restored.id, source.id)
        XCTAssertNil(restored.nickname)
        XCTAssertEqual(restored.displayName, "nas.example:8096")
    }

    private final class StubProtocol: URLProtocol {
        static var handler: ((URLRequest) -> (Int, Data))?
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            guard let handler = Self.handler else { return }
            let (status, data) = handler(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(
                url: request.url!, statusCode: status, httpVersion: nil,
                headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    func testMusicLibrariesAndPagedCatalogUseHeaderAuthentication() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); StubProtocol.handler = nil }
        var requested: [String] = []
        StubProtocol.handler = { request in
            requested.append(request.url!.path)
            XCTAssertFalse(request.url!.absoluteString.contains("secret-token"))
            XCTAssertTrue(request.value(forHTTPHeaderField: "Authorization")!.contains("secret-token"))
            if request.url!.path == "/UserViews" {
                return (200, Data("""
                  {"Items":[{"Id":"music1","Name":"Music","CollectionType":"music"},
                    {"Id":"movies1","Name":"Movies","CollectionType":"movies"}],
                   "TotalRecordCount":2}
                  """.utf8))
            }
            XCTAssertEqual(URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "ParentId" })?.value, "music1")
            return (200, Data("""
              {"Items":[{"Id":"song1","Name":"A Song","Artists":["Singer"]}],
               "TotalRecordCount":1}
              """.utf8))
        }
        let source = JellyfinSource(serverURL: URL(string: "https://music.example.test")!)
        let client = JellyfinClient(source: source, session: session)
        let libraries = try await client.musicLibraries(userID: "user1", token: "secret-token")
        XCTAssertEqual(libraries.map(\.id), ["music1"])
        let items = try await client.audioCatalog(libraryID: "music1", userID: "user1", token: "secret-token")
        XCTAssertEqual(items.map(\.id), ["song1"])
        XCTAssertEqual(items.map(\.glowBobbinLibraryID), ["music1"])
        XCTAssertEqual(requested, ["/UserViews", "/Items"])
    }

    func testMissingMusicLibraryCanBeDistinguishedFromOtherCatalogFailures() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); StubProtocol.handler = nil }
        var status = 404
        StubProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/Users/user1/Items/library1")
            XCTAssertTrue(request.value(forHTTPHeaderField: "Authorization")!.contains("secret-token"))
            return (status, Data())
        }
        let source = JellyfinSource(serverURL: URL(string: "https://music.example.test")!)
        let client = JellyfinClient(source: source, session: session)

        let missing = try await client.musicLibraryExists(
            libraryID: "library1", userID: "user1", token: "secret-token")
        XCTAssertFalse(missing)
        status = 200
        let present = try await client.musicLibraryExists(
            libraryID: "library1", userID: "user1", token: "secret-token")
        XCTAssertTrue(present)
    }

    func testPlaylistsAndAppendUseAuthenticatedServerEndpoints() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); StubProtocol.handler = nil }
        var requests: [URLRequest] = []
        StubProtocol.handler = { request in
            requests.append(request)
            XCTAssertFalse(request.url!.absoluteString.contains("secret-token"))
            XCTAssertTrue(request.value(forHTTPHeaderField: "Authorization")!.contains("secret-token"))
            if request.httpMethod == "POST" { return (204, Data()) }
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
            XCTAssertEqual(query.first { $0.name == "IncludeItemTypes" }?.value, "Playlist")
            XCTAssertEqual(query.first { $0.name == "UserId" }?.value, "user1")
            return (200, Data("""
              {"Items":[{"Id":"playlist1","Name":"e.lav"}],"TotalRecordCount":1}
              """.utf8))
        }
        let source = JellyfinSource(serverURL: URL(string: "https://music.example.test")!)
        let client = JellyfinClient(source: source, session: session)
        let playlists = try await client.playlists(userID: "user1", token: "secret-token")
        XCTAssertEqual(playlists, [.init(id: "playlist1", name: "e.lav")])
        try await client.addToPlaylist(playlistID: playlists[0].id,
                                       itemIDs: ["song1", "song2"],
                                       userID: "user1", token: "secret-token")
        XCTAssertEqual(requests.map { $0.url!.path }, ["/Items", "/Playlists/playlist1/Items"])
        XCTAssertEqual(requests[1].httpMethod, "POST")
        let appendQuery = URLComponents(url: requests[1].url!, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(appendQuery.first { $0.name == "Ids" }?.value, "song1,song2")
        XCTAssertEqual(appendQuery.first { $0.name == "UserId" }?.value, "user1")
    }

    func testPlaylistEntriesPreserveDuplicatesAndMoveByEntryID() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); StubProtocol.handler = nil }
        var requests: [URLRequest] = []
        StubProtocol.handler = { request in
            requests.append(request)
            XCTAssertTrue(request.value(forHTTPHeaderField: "Authorization")!.contains("secret-token"))
            XCTAssertFalse(request.url!.absoluteString.contains("secret-token"))
            if request.httpMethod != "GET" { return (204, Data()) }
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
            XCTAssertEqual(query.first { $0.name == "UserId" }?.value, "user1")
            return (200, Data("""
              {"Items":[
                {"Id":"song1","PlaylistItemId":"entry1","Type":"Audio","Name":"Song"},
                {"Id":"song1","PlaylistItemId":"entry2","Type":"Audio","Name":"Song"}],
               "TotalRecordCount":2}
              """.utf8))
        }
        let source = JellyfinSource(serverURL: URL(string: "https://music.example.test")!)
        let client = JellyfinClient(source: source, session: session)
        let entries = try await client.playlistEntries(
            playlistID: "playlist1", userID: "user1", token: "secret-token")
        XCTAssertEqual(entries.map(\.item.id), ["song1", "song1"])
        XCTAssertEqual(entries.map(\.playlistItemID), ["entry1", "entry2"])
        try await client.movePlaylistEntry(playlistID: "playlist1", entryID: "entry2",
                                           to: 0, token: "secret-token")
        try await client.removePlaylistEntries(playlistID: "playlist1", entryIDs: ["entry1"],
                                               token: "secret-token")
        XCTAssertEqual(requests.map { $0.url!.path }, [
            "/Playlists/playlist1/Items",
            "/Playlists/playlist1/Items/entry2/Move/0",
            "/Playlists/playlist1/Items"
        ])
        XCTAssertEqual(requests.map(\.httpMethod), ["GET", "POST", "DELETE"])
        let deleteQuery = URLComponents(url: requests[2].url!, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(deleteQuery.first { $0.name == "EntryIds" }?.value, "entry1")
    }

    func testPlaylistDragDestinationAccountsForRemovedSourceRow() {
        XCTAssertEqual(JellyfinPlaylistMove.destination(from: 1, dropRow: 4, count: 4), 3)
        XCTAssertEqual(JellyfinPlaylistMove.destination(from: 3, dropRow: 1, count: 4), 1)
        XCTAssertNil(JellyfinPlaylistMove.destination(from: 1, dropRow: 2, count: 4))
        XCTAssertNil(JellyfinPlaylistMove.destination(from: 0, dropRow: 5, count: 4))
    }

    func testAudioCatalogFetchesEveryPageForRemoteCategoryViews() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); StubProtocol.handler = nil }
        var startIndexes: [Int] = []
        StubProtocol.handler = { request in
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
            let start = Int(query.first { $0.name == "StartIndex" }?.value ?? "-1")!
            startIndexes.append(start)
            XCTAssertEqual(query.first { $0.name == "Recursive" }?.value, "true")
            XCTAssertEqual(query.first { $0.name == "IncludeItemTypes" }?.value, "Audio")
            let range = start == 0 ? 0..<500 : 500..<501
            let entries = range.map { "{\"Id\":\"item\($0)\",\"Name\":\"Song \($0)\",\"Type\":\"Audio\"}" }
                .joined(separator: ",")
            return (200, Data("{\"Items\":[\(entries)],\"TotalRecordCount\":501}".utf8))
        }
        let source = JellyfinSource(serverURL: URL(string: "https://music.example.test")!)
        let found = try await JellyfinClient(source: source, session: session).audioCatalog(
            libraryID: "music1", userID: "user1", token: "secret-token")
        XCTAssertEqual(found.count, 501)
        XCTAssertEqual(startIndexes, [0, 500])
    }

    func testAudioCatalogCanFetchItemsChangedSinceSnapshot() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); StubProtocol.handler = nil }
        let since = Date(timeIntervalSince1970: 1_700_000_000)
        StubProtocol.handler = { request in
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
            XCTAssertEqual(query.first { $0.name == "MinDateLastSaved" }?.value,
                           ISO8601DateFormatter().string(from: since))
            XCTAssertEqual(query.first { $0.name == "ParentId" }?.value, "music1")
            XCTAssertEqual(query.first { $0.name == "IncludeItemTypes" }?.value, "Audio")
            return (200, Data("""
              {"Items":[{"Id":"changed1","Name":"Updated Song","Type":"Audio"}],
               "TotalRecordCount":1}
              """.utf8))
        }
        let source = JellyfinSource(serverURL: URL(string: "https://music.example.test")!)
        let items = try await JellyfinClient(source: source, session: session).audioCatalog(
            libraryID: "music1", userID: "user1", token: "secret-token", modifiedSince: since)
        XCTAssertEqual(items.map(\.id), ["changed1"])
    }

    func testStaticStreamKeepsTokenOutOfURL() throws {
        let source = JellyfinSource(serverURL: URL(string: "http://nas.example:8096")!)
        let request = try JellyfinClient(source: source).streamRequest(
            itemID: "dee621957e0d2c30ff52a35eec2e2711",
            token: "secret-token", range: 100..<200)
        XCTAssertEqual(request.url?.path, "/Audio/dee621957e0d2c30ff52a35eec2e2711/stream")
        XCTAssertEqual(URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?
            .queryItems?.first?.value, "true")
        XCTAssertFalse(request.url!.absoluteString.contains("secret-token"))
        XCTAssertTrue(request.value(forHTTPHeaderField: "Authorization")!.contains("secret-token"))
        XCTAssertEqual(request.value(forHTTPHeaderField: "Range"), "bytes=100-199")
    }

    func testSearchAudioUsesServerSearchAndHeaderAuthentication() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); StubProtocol.handler = nil }
        StubProtocol.handler = { request in
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
            XCTAssertEqual(request.url?.path, "/Items")
            XCTAssertEqual(query.first { $0.name == "SearchTerm" }?.value, "Blue Moon")
            XCTAssertEqual(query.first { $0.name == "ParentId" }?.value, "music1")
            XCTAssertEqual(query.first { $0.name == "IncludeItemTypes" }?.value, "Audio")
            XCTAssertEqual(query.first { $0.name == "Recursive" }?.value, "true")
            XCTAssertFalse(request.url!.absoluteString.contains("secret-token"))
            XCTAssertTrue(request.value(forHTTPHeaderField: "Authorization")!.contains("secret-token"))
            return (200, Data("""
              {"Items":[{"Id":"song1","Name":"Blue Moon","Artists":["Singer"]}]}
              """.utf8))
        }
        let source = JellyfinSource(serverURL: URL(string: "https://music.example.test")!)
        let found = try await JellyfinClient(source: source, session: session).searchAudio(
            " Blue Moon ", userID: "user1", token: "secret-token", parentID: "music1")
        XCTAssertEqual(found.map(\.id), ["song1"])
    }

    func testSearchMusicIncludesBrowsableContainersAndAudioWithinParent() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); StubProtocol.handler = nil }
        StubProtocol.handler = { request in
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
            XCTAssertEqual(query.first { $0.name == "ParentId" }?.value, "music1")
            XCTAssertEqual(query.first { $0.name == "IncludeItemTypes" }?.value,
                           "Audio,MusicAlbum,MusicArtist,Folder")
            XCTAssertEqual(query.first { $0.name == "Recursive" }?.value, "true")
            return (200, Data("""
              {"Items":[{"Id":"artist1","Name":"Blue","Type":"MusicArtist"},
                        {"Id":"album1","Name":"Blue Moon","Type":"MusicAlbum"},
                        {"Id":"folder1","Name":"Blue Files","Type":"Folder"},
                        {"Id":"song1","Name":"Blue Moon","Type":"Audio"},
                        {"Id":"movie1","Name":"Blue Moon","Type":"Movie"}]}
              """.utf8))
        }
        let source = JellyfinSource(serverURL: URL(string: "https://music.example.test")!)
        let found = try await JellyfinClient(source: source, session: session).searchMusic(
            "Blue", userID: "user1", token: "secret-token", parentID: "music1")
        XCTAssertEqual(found.map(\.id), ["artist1", "album1", "folder1", "song1"])
    }

    func testBrowseChildrenReturnsMusicContainersAndSongs() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); StubProtocol.handler = nil }
        StubProtocol.handler = { request in
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
            XCTAssertEqual(query.first { $0.name == "ParentId" }?.value, "music1")
            XCTAssertEqual(query.first { $0.name == "Recursive" }?.value, "false")
            return (200, Data("""
              {"Items":[{"Id":"folder1","Name":"Albums","Type":"Folder","IsFolder":true},
                        {"Id":"song1","Name":"Song","Type":"Audio"},
                        {"Id":"movie1","Name":"Movie","Type":"Movie"}],
               "TotalRecordCount":3}
              """.utf8))
        }
        let source = JellyfinSource(serverURL: URL(string: "https://music.example.test")!)
        let found = try await JellyfinClient(source: source, session: session).browseChildren(
            parentID: "music1", userID: "user1", token: "secret-token")
        XCTAssertEqual(found.map(\.id), ["folder1", "song1"])
    }

    func testArtworkRequestKeepsTokenOutOfURL() throws {
        let source = JellyfinSource(serverURL: URL(string: "http://nas.example:8096")!)
        let request = try JellyfinClient(source: source).imageRequest(
            itemID: "album456", imageTag: "cover-v2", maxWidth: 400, token: "secret-token")
        XCTAssertEqual(request.url?.path, "/Items/album456/Images/Primary")
        let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(query?.first { $0.name == "Tag" }?.value, "cover-v2")
        XCTAssertEqual(query?.first { $0.name == "MaxWidth" }?.value, "400")
        XCTAssertFalse(request.url!.absoluteString.contains("secret-token"))
        XCTAssertTrue(request.value(forHTTPHeaderField: "Authorization")!.contains("secret-token"))
    }

    func testSourceStoreContainsOnlyNonSecretFields() throws {
        let suite = "jellyfin-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite); JellyfinSourceStore.defaults = .standard }
        JellyfinSourceStore.defaults = defaults
        let source = JellyfinSource(serverURL: URL(string: "https://music.example.test")!,
                                    serverID: "server", userID: "user")
        try JellyfinSourceStore.save(source)
        XCTAssertEqual(JellyfinSourceStore.source(id: source.id), source)
        let data = defaults.data(forKey: "glowbobbin.jellyfin.sources")!
        XCTAssertFalse(String(data: data, encoding: .utf8)!.contains("accessToken"))
    }

    func testSourceLabelKeepsPortToDistinguishServersOnSameHost() {
        let jellyfin = JellyfinSource(serverURL: URL(string: "http://nas.example:32786")!)
        XCTAssertEqual(jellyfin.hostPortLabel, "nas.example:32786")
        let other = JellyfinSource(serverURL: URL(string: "http://nas.example:32400")!)
        XCTAssertNotEqual(jellyfin.hostPortLabel, other.hostPortLabel)
    }

    func testConnectionAcceptsMagicDNSHostnameWithoutScheme() {
        XCTAssertEqual(JellyfinConnectionUI.parseServerURL("nas.example-tailnet.ts.net:32786")?.absoluteString,
                       "http://nas.example-tailnet.ts.net:32786")
        XCTAssertEqual(JellyfinConnectionUI.parseServerURL("nas:32786")?.absoluteString,
                       "http://nas:32786")
        XCTAssertEqual(JellyfinConnectionUI.parseServerURL("https://nas.example-tailnet.ts.net:32786/web/index.html")?.absoluteString,
                       "https://nas.example-tailnet.ts.net:32786")
        XCTAssertNil(JellyfinConnectionUI.parseServerURL("ftp://nas:32786"))
    }

    func testOriginalDownloadUsesHeaderAuthenticationAndValidatesItemID() throws {
        let client = JellyfinClient(source: JellyfinSource(serverURL: URL(string: "https://music.example.test")!))
        let request = try client.downloadRequest(itemID: "abc123", token: "download-secret")
        XCTAssertEqual(request.url?.path, "/Items/abc123/Download")
        XCTAssertNil(request.url?.query)
        XCTAssertTrue(request.value(forHTTPHeaderField: "Authorization")?.contains("download-secret") == true)
        XCTAssertFalse(request.url?.absoluteString.contains("download-secret") == true)
        XCTAssertThrowsError(try client.downloadRequest(itemID: "../escape", token: "download-secret"))
    }

    func testRemoteBrowserWaitsForConnectBeforeLoadingSavedToken() throws {
        let suite = "jellyfin-browser-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let path = NSTemporaryDirectory() + "jellyfin-browser-\(UUID().uuidString).sqlite"
        defer {
            defaults.removePersistentDomain(forName: suite)
            JellyfinSourceStore.defaults = .standard
            try? FileManager.default.removeItem(atPath: path)
        }
        JellyfinSourceStore.defaults = defaults
        let source = JellyfinSource(serverURL: URL(string: "https://music.example.test")!, userID: "user")
        try JellyfinSourceStore.save(source)
        let database = try XCTUnwrap(LibraryDatabase(path: path))
        var tokenLoads = 0
        let browser = JellyfinRemoteBrowserWindowController(
            database: database,
            tokenLoader: { sourceID, userID in
                XCTAssertEqual(sourceID, source.id)
                XCTAssertEqual(userID, "user")
                tokenLoads += 1
                return nil
            },
            onConnect: {}, onAdded: { _ in }, onPlay: { _ in },
            onPlayNext: { _ in }, onQueue: { _ in },
            onPlayItem: { _ in }, onSignOut: { _ in })
        XCTAssertNotNil(browser.window)
        let buttons = browser.window?.contentView?.subviews.compactMap { $0 as? NSButton } ?? []
        XCTAssertEqual(buttons.first { $0.title == "Add to Playlist" }?.isEnabled, false)
        XCTAssertEqual(buttons.first { $0.title == "Save Selected Songs to My Library" }?.isEnabled, false)
        let managementButtons = browser.serverManagementView.subviews.flatMap { $0.subviews }.compactMap { $0 as? NSButton }
        XCTAssertTrue(managementButtons.contains { $0.title == "Connect" && $0.isEnabled })
        XCTAssertTrue(managementButtons.contains { $0.title == "Play by ID…" && $0.isEnabled })
        XCTAssertFalse(managementButtons.contains { $0 is NSPopUpButton })
        XCTAssertEqual(managementButtons.first { $0.title == "Sign Out" }?.isEnabled, true)
        let pickers = browser.window?.contentView?.subviews.compactMap { $0 as? NSPopUpButton } ?? []
        let serverPicker = try XCTUnwrap(pickers.first { $0.item(at: 0)?.representedObject as? String == source.id.uuidString })
        let libraryPicker = try XCTUnwrap(pickers.first { $0.item(at: 0)?.title == "All Libraries" })
        serverPicker.menu?.update()
        libraryPicker.menu?.update()
        XCTAssertTrue(try XCTUnwrap(serverPicker.item(at: 0)).isEnabled)
        XCTAssertTrue(try XCTUnwrap(libraryPicker.item(at: 0)).isEnabled)
        XCTAssertFalse(browser.isSidebarSourceConnected(source.id.uuidString))
        XCTAssertFalse(buttons.contains { ($0 as? NSPopUpButton)?.menu?.item(withTitle: "Play by ID…") != nil })
        XCTAssertEqual(tokenLoads, 0)
        browser.refreshSources()
        XCTAssertEqual(tokenLoads, 0)
        browser.connectSelectedServer()
        XCTAssertEqual(tokenLoads, 1)
        func descendants(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap(descendants)
        }
        let managementControls = descendants(browser.serverManagementView)
        let nickname = try XCTUnwrap(managementControls.compactMap { $0 as? NSTextField }
            .first { $0.placeholderString == "Server nickname" })
        nickname.stringValue = "Home Music"
        try XCTUnwrap(managementControls.compactMap { $0 as? NSButton }
            .first { $0.title == "Save Name" }).performClick(nil)
        XCTAssertEqual(browser.sidebarSources.first?.0, "Home Music")
        XCTAssertEqual(browser.sidebarSourceID, source.id.uuidString)
        XCTAssertEqual(JellyfinSourceStore.source(id: source.id)?.nickname, "Home Music")
        XCTAssertEqual(tokenLoads, 1)
        let second = JellyfinSource(serverURL: URL(string: "https://other.example.test")!, nickname: "Home Music")
        try JellyfinSourceStore.save(second)
        browser.refreshSources()
        XCTAssertEqual(browser.sidebarSources.count, 2)
        XCTAssertEqual(Set(browser.sidebarSources.map { $0.1 }).count, 2)
        var shortcut = MusicShortcut(name: "Albums", remote: true, sourceID: source.id,
            category: 2, libraryID: "collection-not-loaded-yet", query: "BT")
        shortcut.sort = "year"
        shortcut.ascending = false
        browser.restoreShortcut(shortcut)
        let restored = try XCTUnwrap(browser.captureShortcut())
        XCTAssertEqual(restored.sourceID, source.id)
        XCTAssertEqual(restored.category, 2)
        XCTAssertEqual(restored.libraryID, "collection-not-loaded-yet")
        XCTAssertEqual(restored.query, "BT")
        XCTAssertEqual(restored.sort, "year")
        XCTAssertFalse(restored.ascending)
        XCTAssertEqual(tokenLoads, 2)
        XCTAssertFalse(browser.isSidebarSourceConnected(source.id.uuidString))
    }

    func testCatalogCacheReusesMetadataOnlyForTheSameServerAndUser() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("glowbobbin-catalog-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = JellyfinCatalogCache(directory: directory)
        let source = JellyfinSource(serverURL: URL(string: "https://music.example.test")!,
                                    serverID: "server-a", userID: "user-a")
        let item = try JSONDecoder().decode(JellyfinClient.CatalogItem.self, from: Data("""
          {"Id":"track1","Type":"Audio","Name":"First Light","Artists":["North Coast"],
           "Album":"Blue Hour","RunTimeTicks":2020000000}
          """.utf8))
        cache.save(items: [item], source: source, userID: "user-a")
        XCTAssertEqual(cache.load(source: source, userID: "user-a")?.items.first?.name,
                       "First Light")
        let libraries = [JellyfinClient.MusicLibrary(id: "music-a", name: "Music", collectionType: "music")]
        cache.save(items: [item], source: source, userID: "user-a", libraries: libraries,
                   failedLibraries: ["music-a": "HTTP 400"])
        XCTAssertEqual(cache.load(source: source, userID: "user-a")?.libraries, libraries)
        XCTAssertEqual(cache.load(source: source, userID: "user-a")?.failedLibraries,
                       ["music-a": "HTTP 400"])
        XCTAssertGreaterThan(cache.sizeInBytes(), 0)
        XCTAssertNil(cache.load(source: source, userID: "user-b"))
        var replacedServer = source
        replacedServer.serverID = "server-b"
        XCTAssertNil(cache.load(source: replacedServer, userID: "user-a"))
        cache.delete(sourceID: source.id)
        XCTAssertNil(cache.load(source: source, userID: "user-a"))
        cache.save(items: [item], source: source, userID: "user-a")
        cache.clear()
        XCTAssertEqual(cache.sizeInBytes(), 0)
        XCTAssertNil(cache.load(source: source, userID: "user-a"))
    }

    func testCatalogChangesReplaceExistingItemsAndAppendNewOnes() throws {
        func item(_ id: String, _ name: String) throws -> JellyfinClient.CatalogItem {
            try JSONDecoder().decode(JellyfinClient.CatalogItem.self,
                from: Data("{\"Id\":\"\(id)\",\"Name\":\"\(name)\"}".utf8))
        }
        let result = JellyfinCatalogCache.merging(
            [try item("a", "Old"), try item("b", "Second")],
            changes: [try item("a", "Updated"), try item("c", "Third")])
        XCTAssertEqual(result.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(result.map(\.name), ["Updated", "Second", "Third"])
    }
}
