import XCTest
@testable import GlowBobbin

final class SearchTypesTests: XCTestCase {
    func testResultConstruction() {
        let ref = ProviderItemRef(provider: .library, handle: "/music/a.mp3")
        let r = SearchResult(id: "library:/music/a.mp3", provider: .library,
                             kind: .song, title: "A", subtitle: "Artist",
                             duration: 12, ref: ref)
        XCTAssertEqual(r.provider, .library)
        XCTAssertEqual(r.kind, .song)
        XCTAssertEqual(r.ref.handle, "/music/a.mp3")
        XCTAssertEqual(SearchKind.allCases.count, 3)
    }
}
