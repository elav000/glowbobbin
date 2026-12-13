// Tests/GlowBobbinTests/SearchServiceTests.swift
import XCTest
@testable import GlowBobbin

private final class FakeProvider: SearchProvider {
    let id: ProviderID
    let displayName: String
    var isAvailable: Bool
    private let kinds: Set<SearchKind>
    init(id: ProviderID, name: String, available: Bool, kinds: Set<SearchKind>) {
        self.id = id; self.displayName = name; self.isAvailable = available; self.kinds = kinds
    }
    func supportedKinds() -> Set<SearchKind> { kinds }
    func search(_ query: String, kinds: Set<SearchKind>) async -> [SearchResult] {
        [SearchResult(id: "\(id.rawValue):\(query)", provider: id, kind: .song,
                      title: "\(displayName):\(query)", subtitle: nil, duration: nil,
                      ref: ProviderItemRef(provider: id, handle: query))]
    }
    func tracks(for ref: ProviderItemRef) async -> [Track] { [] }
}

final class SearchServiceTests: XCTestCase {
    func testEmptyQueryReturnsNothing() async {
        let p = FakeProvider(id: .library, name: "Library", available: true, kinds: [.song])
        let out = await SearchService(providers: [p]).search("  ", scope: [.library], kinds: [.song])
        XCTAssertTrue(out.isEmpty)
    }

    func testSkipsUnavailableAndOutOfScope() async {
        let lib = FakeProvider(id: .library, name: "Library", available: true, kinds: [.song])
        let out = await SearchService(providers: [lib])
            .search("x", scope: [.library], kinds: [.song])
        XCTAssertEqual(out.map(\.provider), [.library])

        let off = FakeProvider(id: .library, name: "Library", available: false, kinds: [.song])
        let out2 = await SearchService(providers: [off]).search("x", scope: [.library], kinds: [.song])
        XCTAssertTrue(out2.isEmpty)

        // Available provider, but its id is not in scope -> skipped.
        let scopeMiss = FakeProvider(id: .library, name: "Library", available: true, kinds: [.song])
        let out3 = await SearchService(providers: [scopeMiss]).search("x", scope: [], kinds: [.song])
        XCTAssertTrue(out3.isEmpty)
    }

    func testSkipsWhenKindIntersectionEmpty() async {
        let lib = FakeProvider(id: .library, name: "Library", available: true, kinds: [.song])
        let out = await SearchService(providers: [lib]).search("x", scope: [.library], kinds: [.album])
        XCTAssertTrue(out.isEmpty)
    }
}
