import Foundation
import XCTest
@testable import MemoLine

final class MemoLineTests: XCTestCase {
    func testStoredMemoKeepsItsFieldsAndDerivedTilt() throws {
        let stored = Data("""
            [{"id":"FF000000-0000-0000-0000-000000000001","text":"備忘 🌿","paper":"mint","createdAt":123}]
            """.utf8)
        let memos = try JSONDecoder().decode([Memo].self, from: stored)
        let memo = try XCTUnwrap(memos.first)

        XCTAssertEqual(memos.count, 1)
        XCTAssertEqual(memo.id.uuidString, "FF000000-0000-0000-0000-000000000001")
        XCTAssertEqual(memo.text, "備忘 🌿")
        XCTAssertEqual(memo.paper, .mint)
        XCTAssertEqual(memo.createdAt, Date(timeIntervalSinceReferenceDate: 123))
        XCTAssertEqual(memo.tilt, 2.5)

        let encoded = try JSONEncoder().encode(memos)
        let reloaded = try JSONDecoder().decode([Memo].self, from: encoded)
        XCTAssertEqual(reloaded, memos)
        XCTAssertEqual(reloaded.first?.tilt, memo.tilt)
    }

    func testRopeIsSymmetricAndHandlesZeroWidth() {
        XCTAssertEqual(Layout.ropeY(x: 0, width: 0), Layout.ropeTop)
        XCTAssertEqual(Layout.ropeY(x: 250, width: 1_000),
                       Layout.ropeY(x: 750, width: 1_000), accuracy: 0.001)
        XCTAssertEqual(Layout.ropeY(x: 2_000, width: 4_000), Layout.ropeTop + 30)
    }
}
