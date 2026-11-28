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

    func testDisallowedGapDoesNotStartAndLeavingMidBatchKeepsVerifiedProgress() {
        let parked = CatchUp.run(untilId: "100", toward: ["090"], shouldRequest: { false }) { _ in
            XCTFail("Hidden feed requested a page")
            return nil
        }
        XCTAssertEqual(parked.stop, .paused)
        XCTAssertTrue(parked.ids.isEmpty)

        var requests: [String?] = []
        let interrupted = CatchUp.run(untilId: "100", toward: ["090"], shouldRequest: { requests.isEmpty }) { cursor in
            requests.append(cursor)
            return ["099", "098"]
        }
        XCTAssertEqual(requests, ["100"])
        XCTAssertEqual(interrupted.stop, .paused)
        XCTAssertEqual(interrupted.gapState, .ready)
        XCTAssertEqual(interrupted.ids, ["099", "098"])

        let resumed = walk(from: interrupted.ids.last, toward: ["090"], pages: [["097", "090"]])
        XCTAssertEqual(resumed.requests, ["098"])
        XCTAssertEqual(resumed.outcome.stop, .connected)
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
        XCTAssertEqual(result.outcome.stop, .crossed)
        XCTAssertEqual(result.outcome.ids, ["095"])
        XCTAssertEqual(result.requests, ["100"])
    }

    func testDeletedBoundaryMakesGapUnavailableWithoutMergingOrRetryingCursor() throws {
        let id = UUID()
        var coverage = Coverage(cachedIDs: ["090", "087"])
        coverage.prepend(["100"], gapID: id)
        // The first response passes the deleted 090 without returning any cached ID.
        let result = walk(from: coverage.segments[0].last, toward: coverage.segments[1], pages: [["089", "088"]])
        XCTAssertEqual(result.requests, ["100"])
        XCTAssertEqual(result.outcome.stop, .crossed)
        let state = try XCTUnwrap(result.outcome.gapState)
        XCTAssertEqual(state, .unavailable)
        XCTAssertFalse(state.canRequest)
        coverage.fill(at: 0, with: result.outcome.ids, connected: result.outcome.stop == .connected)
        XCTAssertEqual(coverage.segments, [["100"], ["090", "087"]])
        XCTAssertEqual(coverage.gapIDs, [id])
    }

    func testSamePageOverlapStillClosesGapWhenBoundaryWasDeleted() {
        let result = walk(from: "100", toward: ["090", "087"], pages: [["095", "089", "087"]])
        XCTAssertEqual(result.outcome.stop, .connected)
        XCTAssertNil(result.outcome.gapState)
        XCTAssertEqual(result.outcome.ids, ["095"])
    }

    func testRemovalPatchPreservesSurvivingNodeAndGapIdentity() {
        let removed = NoteNode(main: "060", incompleteHeader: nil, replies: [])
        let survivor = NoteNode(main: "020", incompleteHeader: nil, replies: [])
        let gap = TimelineSource.Gap(id: UUID(), state: .unavailable)
        let patch = TimelineSource.Patch(kind: .remove(presentationIDs: [removed.presentationID]), order: 2, rows: [])
        let rows = patch.applying(to: [.note(removed), .gap(gap), .note(survivor)])
        XCTAssertEqual(rows.count, 2)
        guard case let .gap(remainingGap) = rows.first, case let .note(remainingNote) = rows.last else {
            return XCTFail("Unexpected removal result")
        }
        XCTAssertEqual(remainingGap, gap)
        XCTAssertTrue(remainingNote === survivor)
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
        let partial = TimelineSource.Patch(kind: .splice(gapID: id), order: 3, rows: [.note(inserted), .gap(.init(id: id, state: .retry))])
        let resolved = TimelineSource.Patch(kind: .splice(gapID: id), order: 4, rows: [])
        let rows = partial.applying(to: starting)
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
