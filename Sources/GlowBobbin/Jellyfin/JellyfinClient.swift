import Foundation
import Security

struct JellyfinSource: Codable, Equatable {
    let id: UUID
    var serverURL: URL
    var nickname: String?
    var serverID: String?
    var userID: String?
    var deviceID: String

    init(id: UUID = UUID(), serverURL: URL, serverID: String? = nil,
         userID: String? = nil, deviceID: String = UUID().uuidString, nickname: String? = nil) {
        self.id = id
        self.serverURL = serverURL
        self.nickname = nickname
        self.serverID = serverID
        self.userID = userID
        self.deviceID = deviceID
    }

    var displayName: String {
        let name = nickname?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? hostPortLabel : name
    }

    var hostPortLabel: String {
        let host = serverURL.host ?? serverURL.absoluteString
        return serverURL.port.map { "\(host):\($0)" } ?? host
    }
}

enum JellyfinSourceStore {
    static var defaults: UserDefaults = .standard
    private static let key = "glowbobbin.jellyfin.sources"

    static func all() -> [JellyfinSource] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([JellyfinSource].self, from: data)) ?? []
    }

    static func source(id: UUID) -> JellyfinSource? {
        all().first { $0.id == id }
    }

    static func save(_ source: JellyfinSource) throws {
        var sources = all()
        if let index = sources.firstIndex(where: { $0.id == source.id }) {
            sources[index] = source
        } else {
            sources.append(source)
        }
        defaults.set(try JSONEncoder().encode(sources), forKey: key)
    }

    static func delete(id: UUID) throws {
        var sources = all()
        if let source = sources.first(where: { $0.id == id }), let userID = source.userID {
            try JellyfinTokenStore.delete(sourceID: id, userID: userID)
        }
        sources.removeAll { $0.id == id }
        defaults.set(try JSONEncoder().encode(sources), forKey: key)
        JellyfinCatalogCache().delete(sourceID: id)
        JellyfinPlaylistCache.delete(sourceID: id)
        JellyfinArtworkCache().delete(sourceID: id)
    }
}

enum JellyfinError: Error, Equatable {
    case invalidServerURL
    case invalidItemID
    case httpStatus(Int)
    case invalidResponse
    case authorizationPending
    case missingToken
    case network
    case keychain(OSStatus)
}

/// Token values are only stored under the configured source and Jellyfin user.
enum JellyfinTokenStore {
    static let service = "io.github.elav000.glowbobbin.jellyfin"

    static func save(_ token: String, sourceID: UUID, userID: String) throws {
        let account = "\(sourceID.uuidString):\(userID)"
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let value = [kSecValueData as String: Data(token.utf8)]
        let updated = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw JellyfinError.keychain(updated) }
        var item = query
        item[kSecValueData as String] = Data(token.utf8)
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw JellyfinError.keychain(status) }
    }

    static func load(sourceID: UUID, userID: String) throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "\(sourceID.uuidString):\(userID)",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data,
              let token = String(data: data, encoding: .utf8) else {
            throw JellyfinError.keychain(status)
        }
        return token
    }

    static func delete(sourceID: UUID, userID: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "\(sourceID.uuidString):\(userID)"
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw JellyfinError.keychain(status)
        }
    }
}

/// Thin Jellyfin request layer for the one-track playback experiment. Every
/// authenticated request carries its token in the header, never in the URL.
final class JellyfinClient {
    private struct PublicServerInfo: Decodable {
        let id: String
        enum CodingKeys: String, CodingKey { case id = "Id" }
    }

    func serverIdentity() async throws -> String {
        let info: PublicServerInfo = try await json(path: "System/Info/Public")
        return info.id
    }

    struct AudioItem: Decodable {
        let id: String
        let name: String?
        let artists: [String]?
        let runTimeTicks: Int64?

        enum CodingKeys: String, CodingKey {
            case id = "Id", name = "Name", artists = "Artists",
                 runTimeTicks = "RunTimeTicks"
        }

        var duration: TimeInterval? {
            runTimeTicks.map { Double($0) / 10_000_000 }
        }
    }

    struct MusicLibrary: Codable, Equatable {
        let id: String
        let name: String
        let collectionType: String?
        enum CodingKeys: String, CodingKey {
            case id = "Id", name = "Name", collectionType = "CollectionType"
        }
    }

    struct ServerPlaylist: Codable, Equatable {
        let id: String
        let name: String
        enum CodingKeys: String, CodingKey { case id = "Id", name = "Name" }
    }

    struct PlaylistEntry: Decodable {
        let playlistItemID: String
        let item: CatalogItem

        enum CodingKeys: String, CodingKey { case playlistItemID = "PlaylistItemId" }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            playlistItemID = try container.decode(String.self, forKey: .playlistItemID)
            item = try CatalogItem(from: decoder)
        }
    }

    struct CatalogItem: Codable {
        let id: String
        // Set after a library-scoped catalog request; persisted in GlowBobbin's
        // catalog cache so category views can filter without another fetch.
        var glowBobbinLibraryID: String?
        let kind: String?
        let isFolder: Bool?
        let name: String?
        let artists: [String]?
        let albumArtist: String?
        let album: String?
        let albumID: String?
        let container: String?
        let albumPrimaryImageTag: String?
        let imageTags: [String: String?]?
        let indexNumber: Int?
        let parentIndexNumber: Int?
        let productionYear: Int?
        let genres: [String]?
        let runTimeTicks: Int64?
        let mediaSources: [MediaSource]?

        struct MediaSource: Codable {
            let size: Int64?
            let mediaStreams: [MediaStream]?
            enum CodingKeys: String, CodingKey {
                case size = "Size", mediaStreams = "MediaStreams"
            }
        }
        struct MediaStream: Codable {
            let type: String?
            let codec: String?
            let bitRate: Int?
            let sampleRate: Int?
            let channels: Int?
            let bitDepth: Int?
            enum CodingKeys: String, CodingKey {
                case type = "Type", codec = "Codec", bitRate = "BitRate"
                case sampleRate = "SampleRate", channels = "Channels", bitDepth = "BitDepth"
            }
        }
        enum CodingKeys: String, CodingKey {
            case id = "Id", glowBobbinLibraryID = "GlowBobbinLibraryId"
            case kind = "Type", isFolder = "IsFolder"
            case name = "Name", artists = "Artists"
            case albumArtist = "AlbumArtist", album = "Album"
            case albumID = "AlbumId", albumPrimaryImageTag = "AlbumPrimaryImageTag"
            case container = "Container"
            case imageTags = "ImageTags"
            case indexNumber = "IndexNumber", parentIndexNumber = "ParentIndexNumber"
            case productionYear = "ProductionYear", genres = "Genres"
            case runTimeTicks = "RunTimeTicks", mediaSources = "MediaSources"
        }
    }

    private struct ItemPage<T: Decodable>: Decodable {
        let items: [T]
        let totalRecordCount: Int?
        enum CodingKeys: String, CodingKey {
            case items = "Items", totalRecordCount = "TotalRecordCount"
        }
    }

    struct QuickConnectChallenge: Decodable {
        let secret: String
        let code: String

        enum CodingKeys: String, CodingKey { case secret = "Secret", code = "Code" }
    }

    struct AuthenticatedAccount: Decodable {
        let accessToken: String
        let user: User

        struct User: Decodable {
            let id: String
            enum CodingKeys: String, CodingKey { case id = "Id" }
        }
        enum CodingKeys: String, CodingKey {
            case accessToken = "AccessToken", user = "User"
        }
    }

    private struct QuickConnectState: Decodable {
        let authenticated: Bool
        enum CodingKeys: String, CodingKey { case authenticated = "Authenticated" }
    }

    let source: JellyfinSource
    private let session: URLSession

    init(source: JellyfinSource, session: URLSession = .shared) {
        self.source = source
        self.session = session
    }

    func initiateQuickConnect() async throws -> QuickConnectChallenge {
        try await json(path: "QuickConnect/Initiate", method: "POST", body: Data("{}".utf8))
    }

    func isQuickConnectAuthorized(secret: String) async throws -> Bool {
        let state: QuickConnectState = try await json(
            path: "QuickConnect/Connect", query: [URLQueryItem(name: "Secret", value: secret)])
        return state.authenticated
    }

    /// Call only after the displayed code has been approved in another client.
    func finishQuickConnect(secret: String) async throws -> AuthenticatedAccount {
        guard try await isQuickConnectAuthorized(secret: secret) else {
            throw JellyfinError.authorizationPending
        }
        let body = try JSONSerialization.data(withJSONObject: ["Secret": secret])
        let account: AuthenticatedAccount = try await json(
            path: "Users/AuthenticateWithQuickConnect", method: "POST", body: body)
        return account
    }

    func signOut(userID: String) throws {
        try JellyfinTokenStore.delete(sourceID: source.id, userID: userID)
    }

    func audioItem(itemID: String, token: String) async throws -> AudioItem {
        guard !itemID.isEmpty,
              itemID.rangeOfCharacter(from: CharacterSet.alphanumerics.inverted) == nil else {
            throw JellyfinError.invalidItemID
        }
        let request = try makeRequest(path: "Items/\(itemID)", token: token)
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch {
            if let urlError = error as? URLError {
                AppLog.write("jellyfin", "Item request failed with URL error code \(urlError.code.rawValue)")
            }
            throw JellyfinError.network
        }
        guard let response = response as? HTTPURLResponse else { throw JellyfinError.invalidResponse }
        guard (200..<300).contains(response.statusCode) else {
            throw JellyfinError.httpStatus(response.statusCode)
        }
        return try JSONDecoder().decode(AudioItem.self, from: data)
    }

    /// Returns only music libraries visible to the authenticated account.
    func musicLibraries(userID: String, token: String) async throws -> [MusicLibrary] {
        guard !userID.isEmpty, userID.rangeOfCharacter(from: .alphanumerics.inverted) == nil else {
            throw JellyfinError.invalidResponse
        }
        let page: ItemPage<MusicLibrary> = try await json(
            path: "UserViews", query: [URLQueryItem(name: "UserId", value: userID)], token: token)
        return page.items.filter { $0.collectionType?.lowercased() == "music" }
    }

    /// Jellyfin can leave a deleted collection in UserViews while its user item
    /// endpoint already returns 404. Use this only to classify a failed catalog
    /// request; probing every healthy library would add needless round trips.
    func musicLibraryExists(libraryID: String, userID: String, token: String) async throws -> Bool {
        guard validID(libraryID), validID(userID) else { throw JellyfinError.invalidResponse }
        let request = try makeRequest(path: "Users/\(userID)/Items/\(libraryID)", token: token)
        let response: URLResponse
        do { (_, response) = try await session.data(for: request) }
        catch { throw JellyfinError.network }
        guard let http = response as? HTTPURLResponse else { throw JellyfinError.invalidResponse }
        if http.statusCode == 404 { return false }
        guard (200..<300).contains(http.statusCode) else {
            throw JellyfinError.httpStatus(http.statusCode)
        }
        return true
    }

    /// Lists playlists visible to this user. A playlist's declared media type
    /// may not describe its contents, so let the server decide whether it can
    /// accept the selected audio items.
    func playlists(userID: String, token: String) async throws -> [ServerPlaylist] {
        guard validID(userID) else { throw JellyfinError.invalidResponse }
        var result: [ServerPlaylist] = []
        let pageSize = 200
        while true {
            try Task.checkCancellation()
            let page: ItemPage<ServerPlaylist> = try await json(path: "Items", query: [
                URLQueryItem(name: "UserId", value: userID),
                URLQueryItem(name: "Recursive", value: "true"),
                URLQueryItem(name: "IncludeItemTypes", value: "Playlist"),
                URLQueryItem(name: "StartIndex", value: String(result.count)),
                URLQueryItem(name: "Limit", value: String(pageSize)),
                URLQueryItem(name: "EnableTotalRecordCount", value: "true")
            ], token: token)
            if page.items.isEmpty {
                if result.count < (page.totalRecordCount ?? result.count) { throw JellyfinError.invalidResponse }
                break
            }
            result.append(contentsOf: page.items)
            if let total = page.totalRecordCount {
                if result.count >= total { break }
            } else if page.items.count < pageSize { break }
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Playlist entries are returned in their saved order. PlaylistItemId is
    /// distinct from the audio item ID and preserves duplicate occurrences.
    func playlistEntries(playlistID: String, userID: String,
                         token: String) async throws -> [PlaylistEntry] {
        guard validID(playlistID), validID(userID) else { throw JellyfinError.invalidItemID }
        var result: [PlaylistEntry] = []
        let pageSize = 200
        while true {
            try Task.checkCancellation()
            let page: ItemPage<PlaylistEntry> = try await json(
                path: "Playlists/\(playlistID)/Items", query: [
                    URLQueryItem(name: "UserId", value: userID),
                    URLQueryItem(name: "StartIndex", value: String(result.count)),
                    URLQueryItem(name: "Limit", value: String(pageSize))
                ], token: token)
            if page.items.isEmpty {
                if result.count < (page.totalRecordCount ?? result.count) {
                    throw JellyfinError.invalidResponse
                }
                break
            }
            result.append(contentsOf: page.items)
            if let total = page.totalRecordCount {
                if result.count >= total { break }
            } else if page.items.count < pageSize { break }
        }
        return result
    }

    func movePlaylistEntry(playlistID: String, entryID: String, to index: Int,
                           token: String) async throws {
        guard validID(playlistID), validID(entryID), index >= 0 else {
            throw JellyfinError.invalidItemID
        }
        var request = try makeRequest(
            path: "Playlists/\(playlistID)/Items/\(entryID)/Move/\(index)", token: token)
        request.httpMethod = "POST"
        let response: URLResponse
        do { (_, response) = try await session.data(for: request) }
        catch { throw JellyfinError.network }
        guard let http = response as? HTTPURLResponse else { throw JellyfinError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw JellyfinError.httpStatus(http.statusCode) }
    }

    func removePlaylistEntries(playlistID: String, entryIDs: [String],
                               token: String) async throws {
        guard validID(playlistID), !entryIDs.isEmpty,
              entryIDs.allSatisfy(validID) else { throw JellyfinError.invalidItemID }
        for start in stride(from: 0, to: entryIDs.count, by: 100) {
            let ids = entryIDs[start..<min(start + 100, entryIDs.count)]
            var request = try makeRequest(path: "Playlists/\(playlistID)/Items", query: [
                URLQueryItem(name: "EntryIds", value: ids.joined(separator: ","))
            ], token: token)
            request.httpMethod = "DELETE"
            let response: URLResponse
            do { (_, response) = try await session.data(for: request) }
            catch { throw JellyfinError.network }
            guard let http = response as? HTTPURLResponse else { throw JellyfinError.invalidResponse }
            guard (200..<300).contains(http.statusCode) else { throw JellyfinError.httpStatus(http.statusCode) }
        }
    }

    func addToPlaylist(playlistID: String, itemIDs: [String], userID: String,
                       token: String) async throws {
        guard validID(playlistID), validID(userID), !itemIDs.isEmpty,
              itemIDs.allSatisfy(validID) else { throw JellyfinError.invalidItemID }
        // Keep the query bounded for servers and proxies with URL length limits.
        for start in stride(from: 0, to: itemIDs.count, by: 100) {
            let ids = itemIDs[start..<min(start + 100, itemIDs.count)]
            var request = try makeRequest(path: "Playlists/\(playlistID)/Items", query: [
                URLQueryItem(name: "Ids", value: ids.joined(separator: ",")),
                URLQueryItem(name: "UserId", value: userID)
            ], token: token)
            request.httpMethod = "POST"
            let response: URLResponse
            do { (_, response) = try await session.data(for: request) }
            catch { throw JellyfinError.network }
            guard let http = response as? HTTPURLResponse else { throw JellyfinError.invalidResponse }
            guard (200..<300).contains(http.statusCode) else { throw JellyfinError.httpStatus(http.statusCode) }
        }
    }

    private func validID(_ id: String) -> Bool {
        !id.isEmpty && id.rangeOfCharacter(from: .alphanumerics.inverted) == nil
    }

    /// Reads the complete audio listing in bounded API pages. No partial page
    /// set is published to SQLite if a later request fails.
    func audioCatalog(libraryID: String, userID: String, token: String,
                      modifiedSince: Date? = nil) async throws -> [CatalogItem] {
        guard !libraryID.isEmpty, libraryID.rangeOfCharacter(from: .alphanumerics.inverted) == nil,
              !userID.isEmpty, userID.rangeOfCharacter(from: .alphanumerics.inverted) == nil else {
            throw JellyfinError.invalidResponse
        }
        var result: [CatalogItem] = []
        let pageSize = 500
        while true {
            try Task.checkCancellation()
            var query = [
                    URLQueryItem(name: "UserId", value: userID),
                    URLQueryItem(name: "ParentId", value: libraryID),
                    URLQueryItem(name: "Recursive", value: "true"),
                    URLQueryItem(name: "IncludeItemTypes", value: "Audio"),
                    URLQueryItem(name: "Fields", value: "MediaStreams,Genres"),
                    URLQueryItem(name: "StartIndex", value: String(result.count)),
                    URLQueryItem(name: "Limit", value: String(pageSize)),
                    URLQueryItem(name: "EnableTotalRecordCount", value: "true")
                ]
            if let modifiedSince {
                query.append(URLQueryItem(name: "MinDateLastSaved",
                    value: ISO8601DateFormatter().string(from: modifiedSince)))
            }
            let page: ItemPage<CatalogItem> = try await json(
                path: "Items", query: query, token: token)
            if page.items.isEmpty {
                if result.count < (page.totalRecordCount ?? result.count) {
                    throw JellyfinError.invalidResponse
                }
                break
            }
            result.append(contentsOf: page.items.map { item in
                var tagged = item
                tagged.glowBobbinLibraryID = libraryID
                return tagged
            })
            if let total = page.totalRecordCount {
                if result.count >= total { break }
            } else if page.items.count < pageSize { break }
        }
        return result
    }

    /// Searches audio visible to this account without importing a full server library.
    func searchAudio(_ query: String, userID: String, token: String,
                     parentID: String? = nil, limit: Int = 100) async throws -> [CatalogItem] {
        try await searchItems(query, userID: userID, token: token, parentID: parentID,
                              types: "Audio", limit: limit)
    }

    /// Search both playable tracks and browsable music containers beneath a location.
    func searchMusic(_ query: String, userID: String, token: String,
                     parentID: String, limit: Int = 200) async throws -> [CatalogItem] {
        try await searchItems(query, userID: userID, token: token, parentID: parentID,
                              types: "Audio,MusicAlbum,MusicArtist,Folder", limit: limit)
    }

    private func searchItems(_ query: String, userID: String, token: String,
                             parentID: String?, types: String, limit: Int) async throws -> [CatalogItem] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, !userID.isEmpty,
              userID.rangeOfCharacter(from: .alphanumerics.inverted) == nil else {
            return []
        }
        var terms = [
            URLQueryItem(name: "UserId", value: userID),
            URLQueryItem(name: "Recursive", value: "true"),
            URLQueryItem(name: "IncludeItemTypes", value: types),
            URLQueryItem(name: "SearchTerm", value: term),
            URLQueryItem(name: "Fields", value: "MediaStreams,Genres"),
            URLQueryItem(name: "Limit", value: String(min(max(limit, 1), 500)))
        ]
        if let parentID { terms.append(URLQueryItem(name: "ParentId", value: parentID)) }
        let page: ItemPage<CatalogItem> = try await json(path: "Items", query: terms, token: token)
        return page.items.filter { item in
            item.kind == nil || item.kind?.lowercased() == "audio" || item.isFolder == true ||
            ["musicalbum", "musicartist", "folder"].contains(item.kind?.lowercased() ?? "")
        }
    }

    /// Direct children of a music library, artist, album, or folder.
    func browseChildren(parentID: String, userID: String, token: String) async throws -> [CatalogItem] {
        guard !parentID.isEmpty, parentID.rangeOfCharacter(from: .alphanumerics.inverted) == nil,
              !userID.isEmpty, userID.rangeOfCharacter(from: .alphanumerics.inverted) == nil else {
            throw JellyfinError.invalidResponse
        }
        var result: [CatalogItem] = []
        let pageSize = 200
        while true {
            try Task.checkCancellation()
            let page: ItemPage<CatalogItem> = try await json(path: "Items", query: [
                URLQueryItem(name: "UserId", value: userID),
                URLQueryItem(name: "ParentId", value: parentID),
                URLQueryItem(name: "Recursive", value: "false"),
                URLQueryItem(name: "Fields", value: "MediaStreams,Genres"),
                URLQueryItem(name: "StartIndex", value: String(result.count)),
                URLQueryItem(name: "Limit", value: String(pageSize)),
                URLQueryItem(name: "EnableTotalRecordCount", value: "true")
            ], token: token)
            if page.items.isEmpty {
                if result.count < (page.totalRecordCount ?? result.count) { throw JellyfinError.invalidResponse }
                break
            }
            result.append(contentsOf: page.items)
            if let total = page.totalRecordCount {
                if result.count >= total { break }
            } else if page.items.count < pageSize { break }
        }
        return result.filter { item in
            item.kind?.lowercased() == "audio" || item.isFolder == true ||
            ["musicalbum", "musicartist", "folder", "collectionfolder"].contains(item.kind?.lowercased() ?? "")
        }
    }

    /// Original-file download; authorization stays in the header.
    func downloadRequest(itemID: String, token: String) throws -> URLRequest {
        guard !itemID.isEmpty, itemID.rangeOfCharacter(from: CharacterSet.alphanumerics.inverted) == nil else {
            throw JellyfinError.invalidItemID
        }
        return try makeRequest(path: "Items/\(itemID)/Download", token: token)
    }

    func streamRequest(itemID: String, token: String, range: Range<Int64>? = nil) throws -> URLRequest {
        guard !itemID.isEmpty, itemID.rangeOfCharacter(from: CharacterSet.alphanumerics.inverted) == nil else {
            throw JellyfinError.invalidItemID
        }
        var request = try makeRequest(path: "Audio/\(itemID)/stream",
                                      query: [URLQueryItem(name: "static", value: "true")],
                                      token: token)
        if let range {
            request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)",
                             forHTTPHeaderField: "Range")
        }
        return request
    }

    func imageRequest(itemID: String, imageTag: String?, maxWidth: Int,
                      token: String) throws -> URLRequest {
        guard !itemID.isEmpty,
              itemID.rangeOfCharacter(from: .alphanumerics.inverted) == nil else {
            throw JellyfinError.invalidItemID
        }
        var query = [URLQueryItem(name: "MaxWidth", value: String(max(1, maxWidth)))]
        if let imageTag, !imageTag.isEmpty {
            query.append(URLQueryItem(name: "Tag", value: imageTag))
        }
        var request = try makeRequest(path: "Items/\(itemID)/Images/Primary",
                                      query: query, token: token)
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        return request
    }

    private func json<T: Decodable>(path: String, method: String = "GET",
                                    query: [URLQueryItem] = [], body: Data? = nil,
                                    token: String? = nil) async throws -> T {
        var request = try makeRequest(path: path, query: query, token: token)
        request.httpMethod = method
        request.httpBody = body
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch {
            if let urlError = error as? URLError {
                AppLog.write("jellyfin", "Catalog request failed with URL error code \(urlError.code.rawValue)")
            }
            throw JellyfinError.network
        }
        guard let response = response as? HTTPURLResponse else { throw JellyfinError.invalidResponse }
        guard (200..<300).contains(response.statusCode) else {
            throw JellyfinError.httpStatus(response.statusCode)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func makeRequest(path: String, query: [URLQueryItem] = [],
                             token: String? = nil) throws -> URLRequest {
        guard let scheme = source.serverURL.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              source.serverURL.host != nil,
              source.serverURL.user == nil, source.serverURL.password == nil else {
            throw JellyfinError.invalidServerURL
        }
        let url = source.serverURL.appendingPathComponent(path)
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        parts.queryItems = query.isEmpty ? nil : query
        guard let finalURL = parts.url else { throw JellyfinError.invalidServerURL }
        var request = URLRequest(url: finalURL)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        var authorization = "MediaBrowser Client=\"GlowBobbin\", Device=\"macOS\", DeviceId=\"\(source.deviceID)\", Version=\"1.0\""
        if let token { authorization += ", Token=\"\(token)\"" }
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        return request
    }
}
