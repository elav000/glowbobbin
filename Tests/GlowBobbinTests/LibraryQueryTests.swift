import XCTest
@testable import GlowBobbin

final class LibraryQueryTests: XCTestCase {
    func testTokensBecomePrefixTerms() {
        XCTAssertEqual(LibraryQuery.ftsMatch(for: "back black"), "\"back\"* \"black\"*")
    }
    func testPunctuationSplitsAndIsDropped() {
        XCTAssertEqual(LibraryQuery.ftsMatch(for: "AC/DC"), "\"AC\"* \"DC\"*")
    }
    func testEmptyOrPunctuationOnly() {
        XCTAssertEqual(LibraryQuery.ftsMatch(for: "   "), "")
        XCTAssertEqual(LibraryQuery.ftsMatch(for: "--"), "")
    }
}
