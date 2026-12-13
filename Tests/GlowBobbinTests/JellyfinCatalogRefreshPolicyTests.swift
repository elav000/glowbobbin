import XCTest
@testable import GlowBobbin

final class JellyfinCatalogRefreshPolicyTests: XCTestCase {
    func testReopenRefreshesOnlyAfterInterval() {
        var policy = JellyfinCatalogRefreshPolicy(minimumInterval: 300)
        let first = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(policy.shouldRefresh(at: first))
        policy.began(at: first)
        XCTAssertFalse(policy.shouldRefresh(at: first.addingTimeInterval(299)))
        XCTAssertTrue(policy.shouldRefresh(at: first.addingTimeInterval(300)))

        // A completed reconciliation starts a new quiet period.
        policy.began(at: first.addingTimeInterval(305))
        XCTAssertFalse(policy.shouldRefresh(at: first.addingTimeInterval(500)))
        policy.reset()
        XCTAssertTrue(policy.shouldRefresh(at: first.addingTimeInterval(500)))
    }
}
