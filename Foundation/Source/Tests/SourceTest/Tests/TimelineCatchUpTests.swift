import Foundation
@testable import Source
import XCTest

final class TimelineCatchUpTests: XCTestCase {
    private typealias CatchUp = TimelineSource.CatchUp
    private typealias Coverage = TimelineSource.Coverage

    func testLatestRequestCountsAsOneOfFourAndResumeUsesLastAcceptedID() {
        let result = walk(toward: ["090", "089"], pages: [
            ["100", "099"], ["098"], ["097", "096"], ["095"], ["094", "090"],
        ])
        XCTAssertEqual(result.requests, [nil, "099", "098", "096"])
        XCTAssertEqual(result.outcome.stop, .budget)
        XCTAssertEqual(result.outcome.ids, ["100", "099", "098", "097", "096", "095"])

        let resume = walk(from: result.outcome.ids.last, toward: ["090", "089"], pages: [["094", "090", "089"]])
        XCTAssertEqual(resume.requests, ["095"])
        XCTAssertEqual(resume.outcome.stop, .connected)
        XCTAssertEqual(resume.outcome.ids, ["094"])
    }

    func testRawIDOverlapDeduplicatesAndDoesNotUseShortPageAsProof() {
        let result = walk(toward: ["090", "089"], pages: [
            ["100", "100", "099"], ["099", "098", "098"], ["097", "090", "089"],
        ])
        XCTAssertEqual(result.outcome.stop, .connected)
        XCTAssertEqual(result.outcome.ids, ["100", "099", "098", "097"])
        XCTAssertEqual(result.requests, [nil, "099", "098"])
    }

    func testCrossingOlderBoundWithoutOverlapNeverMovesCursorPastIt() {
        let result = walk(from: "100", toward: ["090", "087"], pages: [["095", "089", "088"]])
        XCTAssertEqual(result.outcome.stop, .stalled)
        XCTAssertEqual(result.outcome.ids, ["095"])
        XCTAssertEqual(result.requests, ["100"])
    }

    func testTransportFailureAndEmptyPagePreserveProgressWithoutClosingGap() {
        let cases: [([String?]?, CatchUp.Result.Stop)] = [(nil, .failed), ([], .empty)]
        for (page, stop) in cases {
            let result = walk(from: "100", toward: ["090"], pages: [["099", "098"], page])
            XCTAssertEqual(result.outcome.ids, ["099", "098"])
            XCTAssertEqual(result.outcome.stop, stop)
            XCTAssertEqual(result.requests, ["100", "098"])
        }
    }

    func testRepeatOnlyAndReorderedPagesDoNotAdvanceCursor() {
        let pages: [([String], CatchUp.Result.Stop)] = [
            (["100", "100"], .repeated), (["098", "099", "090"], .stalled), (["101", "090"], .stalled),
        ]
        for (page, stop) in pages {
            let result = walk(from: "100", toward: ["090"], pages: [page.map(Optional.some)])
            XCTAssertEqual(result.outcome.stop, stop)
            XCTAssertTrue(result.outcome.ids.isEmpty)
            XCTAssertEqual(result.requests, ["100"])
        }
    }

    func testMissingRawIDCannotProveOverlapOrDiscardPriorVerifiedPages() {
        let result = walk(from: "100", toward: ["090"], pages: [["099"], ["098", nil, "090"]])
        XCTAssertEqual(result.outcome.stop, .stalled)
        XCTAssertEqual(result.outcome.ids, ["099"])
        XCTAssertEqual(result.requests, ["100", "099"])
    }

    func testColdFetchAndOlderPagingMakeOnlyOneRequest() {
        for cursor in [String?.none, "100"] {
            let result = walk(from: cursor, toward: [], pages: [["099"], ["098"]])
            XCTAssertEqual(result.outcome.stop, .connected)
            XCTAssertEqual(result.outcome.ids, ["099"])
            XCTAssertEqual(result.requests, [cursor])
        }
    }

    func testMultipleGapsTrackSeparateCursorsAndHeadCacheOnlyContainsContiguousIDs() {
        var home = Coverage(cachedIDs: ["020", "019"])
        let local = Coverage(cachedIDs: ["018"])
        let olderGap = UUID(), newerGap = UUID()
        home.prepend(["040", "039"], gapID: olderGap)
        home.prepend(["060", "059"], gapID: newerGap)
        home.append(["017"])
        XCTAssertEqual(home.gapIDs, [newerGap, olderGap])
        XCTAssertEqual(home.segments.first, ["060", "059"])
        XCTAssertEqual(home.segments.last?.last, "017")
        home.fill(at: 1, with: ["038"], connected: false)
        XCTAssertEqual(home.segments, [["060", "059"], ["040", "039", "038"], ["020", "019", "017"]])
        home.fill(at: 1, with: ["037"], connected: true)
        XCTAssertEqual(home.gapIDs, [newerGap])
        XCTAssertEqual(home.segments.first, ["060", "059"])
        home.fill(at: 0, with: ["058"], connected: true)
        XCTAssertTrue(home.gapIDs.isEmpty)
        XCTAssertEqual(home.segments, [["060", "059", "058", "040", "039", "038", "037", "020", "019", "017"]])
        XCTAssertEqual(local.segments, [["018"]])
    }

    func testSplicePreservesBothNeighborIdentitiesAndOtherGap() {
        let above = NoteNode(main: "060", incompleteHeader: nil, replies: [])
        let below = NoteNode(main: "020", incompleteHeader: nil, replies: [])
        let inserted = NoteNode(main: "037", incompleteHeader: nil, replies: [])
        let id = UUID(), other = UUID()
        let starting: [TimelineSource.Row] = [.note(above), .gap(.init(id: id, state: .ready)), .note(below), .gap(.init(id: other, state: .ready))]
        let loading = TimelineSource.Patch(kind: .splice(gapID: id), order: 2, rows: [.gap(.init(id: id, state: .loading))])
        let partial = TimelineSource.Patch(kind: .splice(gapID: id), order: 3, rows: [.note(inserted), .gap(.init(id: id, state: .retry))])
        let resolved = TimelineSource.Patch(kind: .splice(gapID: id), order: 4, rows: [])
        let rows = partial.applying(to: loading.applying(to: starting))
        guard case let .note(first) = rows[0], case let .note(second) = rows[1],
              case let .gap(gap) = rows[2], case let .note(third) = rows[3] else { return XCTFail("Unexpected splice order") }
        XCTAssertTrue(first === above && second === inserted && third === below)
        XCTAssertEqual(gap, .init(id: id, state: .retry))
        let final = resolved.applying(to: rows)
        XCTAssertEqual(final.count, 4)
        guard case let .gap(otherGap) = final.last else { return XCTFail("Other gap was removed") }
        XCTAssertEqual(otherGap, .init(id: other, state: .ready))
    }

    private func walk(from cursor: String? = nil, toward segment: [String], pages: [[String?]?]) -> (outcome: CatchUp.Result, requests: [String?]) {
        var requests: [String?] = []
        let outcome = CatchUp.run(untilId: cursor, toward: segment) { untilId in
            requests.append(untilId)
            guard requests.count <= pages.count else {
                XCTFail("Unexpected extra request")
                return nil
            }
            return pages[requests.count - 1]
        }
        return (outcome, requests)
    }
}
