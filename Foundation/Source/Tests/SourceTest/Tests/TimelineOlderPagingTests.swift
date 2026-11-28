@testable import Source
import XCTest

final class TimelineOlderPagingTests: XCTestCase {
    func testProgressAllowsNextCursorAfterPacingButNeverReusesConsumedCursors() {
        var paging = TimelineSource.OlderPaging()
        XCTAssertTrue(paging.canRequest(cursor: "oldest", lineage: 1, now: 0))
        paging.record(.content(throughPatch: 2), cursor: "oldest", lineage: 1, now: 1)
        XCTAssertFalse(paging.canRequest(cursor: "next", lineage: 1, now: 2))
        XCTAssertTrue(paging.canRequest(cursor: "next", lineage: 1, now: 3))
        paging.record(.content(throughPatch: 3), cursor: "next", lineage: 1, now: 4)
        XCTAssertFalse(paging.canRequest(cursor: "oldest", lineage: 1, now: 100))
        XCTAssertFalse(paging.canRequest(cursor: "next", lineage: 1, now: 100))
        XCTAssertTrue(paging.canRequest(cursor: "oldest", lineage: 4, now: 100))
    }

    func testEmptyAndNonAdvancingPagesStopUntilTheRangeIsReplaced() {
        for outcome in [TimelineSource.LatestFetchState.empty, .noVisibleNotes] {
            var paging = TimelineSource.OlderPaging()
            paging.record(outcome, cursor: "tail", lineage: 1, now: 0)
            XCTAssertFalse(paging.canRequest(cursor: "tail", lineage: 1, now: 100))
            XCTAssertFalse(paging.canRequest(cursor: "another", lineage: 1, now: 100))
            XCTAssertTrue(paging.canRequest(cursor: "tail", lineage: 2, now: 100))
        }
    }

    func testFailureBacksOffWithoutConsumingTheCursor() {
        var paging = TimelineSource.OlderPaging()
        paging.record(.failed, cursor: "tail", lineage: 1, now: 1)
        XCTAssertFalse(paging.canRequest(cursor: "tail", lineage: 1, now: 8))
        XCTAssertTrue(paging.canRequest(cursor: "tail", lineage: 1, now: 9))
    }
}
