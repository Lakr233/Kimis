@testable import Source
import XCTest

final class TimelineOlderPagingTests: XCTestCase {
    private typealias OlderPaging = TimelineSource.OlderPaging

    func testProgressAllowsNextCursorAfterPacingButNeverReusesConsumedCursors() {
        var paging = TimelineSource.OlderPaging()
        XCTAssertTrue(paging.canRequest(cursor: "oldest", lineage: 1, now: 0))
        paging.record(.advanced, cursor: "oldest", lineage: 1, now: 1)
        XCTAssertFalse(paging.canRequest(cursor: "next", lineage: 1, now: 2))
        XCTAssertTrue(paging.canRequest(cursor: "next", lineage: 1, now: 3))
        paging.record(.advanced, cursor: "next", lineage: 1, now: 4)
        XCTAssertFalse(paging.canRequest(cursor: "oldest", lineage: 1, now: 100))
        XCTAssertFalse(paging.canRequest(cursor: "next", lineage: 1, now: 100))
        XCTAssertTrue(paging.canRequest(cursor: "oldest", lineage: 4, now: 100))
    }

    func testEmptyAndRepeatOnlyPagesExhaustTheTailEvenForExplicitAccess() {
        for raw: [String?] in [[], ["100", "100"]] {
            let result = OlderPaging.scan(from: "100", userInitiated: false, request: { _ in raw }, resolve: { $0 })
            XCTAssertEqual(result.outcome, .exhausted)
            XCTAssertTrue(result.ids.isEmpty)
            var paging = OlderPaging()
            paging.record(result.outcome, cursor: "100", lineage: 1, now: 0)
            XCTAssertFalse(paging.canRequest(cursor: "100", lineage: 1, now: 100, userInitiated: true))
            XCTAssertFalse(paging.canRequest(cursor: "another", lineage: 1, now: 100))
            XCTAssertTrue(paging.canRequest(cursor: "100", lineage: 2, now: 100))
        }
    }

    func testFilteredRawPagesAdvanceTailAndGestureStopsAtBudget() {
        var requests: [String?] = []
        let result = OlderPaging.scan(from: "100", userInitiated: false) { cursor in
            requests.append(cursor)
            return cursor == "100" ? ["099"] : ["098"]
        } resolve: { _ in [String]() }
        XCTAssertEqual(requests, ["100", "099"])
        XCTAssertEqual(result.ids, ["099", "098"])
        XCTAssertTrue(result.items.isEmpty)
        XCTAssertEqual(result.outcome, .advanced)

        var coverage = TimelineSource.Coverage(cachedIDs: ["100"])
        coverage.append(result.ids)
        XCTAssertEqual(coverage.segments.last?.last, "098")
        var paging = OlderPaging()
        paging.record(result.outcome, cursor: "100", lineage: 1, now: 0)
        XCTAssertFalse(paging.canRequest(cursor: "098", lineage: 1, now: 1))
        XCTAssertTrue(paging.canRequest(cursor: "098", lineage: 1, now: 2))
        XCTAssertFalse(paging.canRequest(cursor: "100", lineage: 1, now: 2))
    }

    func testEmptyFeedTapCanContinueImmediatelyButOnlyRequestsOnePage() {
        var paging = OlderPaging()
        paging.record(.advanced, cursor: "100", lineage: 1, now: 0)
        XCTAssertTrue(paging.canRequest(cursor: "099", lineage: 1, now: 0, userInitiated: true))
        XCTAssertFalse(paging.canRequest(cursor: "100", lineage: 1, now: 0, userInitiated: true))
        var requests: [String?] = []
        let result = OlderPaging.scan(from: "099", userInitiated: true) { cursor in
            requests.append(cursor)
            return ["098"]
        } resolve: { _ in [String]() }
        XCTAssertEqual(requests, ["099"])
        XCTAssertEqual(result.ids, ["098"])
        XCTAssertEqual(result.outcome, .advanced)
    }

    func testFilteredPageCanReachVisibleContentOrEndWithoutDiscardingRawProgress() {
        for secondPage in [["098"], []] {
            let result = OlderPaging.scan(from: "100", userInitiated: false) { cursor in
                cursor == "100" ? ["099"] : secondPage.map(Optional.some)
            } resolve: { $0.filter { $0 == "098" } }
            XCTAssertEqual(result.ids, ["099"] + secondPage)
            XCTAssertEqual(result.items, secondPage)
            XCTAssertEqual(result.outcome, secondPage.isEmpty ? .exhausted : .advanced)
        }
    }

    func testFailureBacksOffWithoutConsumingTheCursor() {
        var paging = TimelineSource.OlderPaging()
        paging.record(.failed, cursor: "tail", lineage: 1, now: 1)
        XCTAssertFalse(paging.canRequest(cursor: "tail", lineage: 1, now: 8))
        XCTAssertTrue(paging.canRequest(cursor: "tail", lineage: 1, now: 9))
    }
}
