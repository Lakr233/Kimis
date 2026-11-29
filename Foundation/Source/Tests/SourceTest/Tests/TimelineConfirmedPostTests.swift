import Foundation
@testable import Network
@testable import Source
import XCTest

final class TimelineConfirmedPostTests: XCTestCase {
    @MainActor
    func testCanonicalResponsePersistsOnlyInRequestAccountAndSelectedFeed() throws {
        let source = try makeSource("author")
        let other = try makeSource("other")
        let timeline = source.timeline(for: .home)
        let result = try response(source, id: "009", changes: ["localOnly": true])
        let wire = try XCTUnwrap(result.result)
        XCTAssertNil(other.persistCreatedNote(result))
        XCTAssertNil(other.notes.retain(wire.id, cold: true))
        XCTAssertFalse(timeline.insertConfirmedPost(wire)) // must be stored first
        let note = try XCTUnwrap(source.persistCreatedNote(result))
        XCTAssertEqual(note.id, "009")
        XCTAssertEqual(source.notes.retain(note.id, cold: true)?.text, "Canonical text")
        XCTAssertEqual(source.notes.retain(note.id, cold: true)?.contentWarning, "Canonical CW")
        XCTAssertTrue(timeline.insertConfirmedPost(wire))
        XCTAssertTrue(timeline.insertConfirmedPost(wire)) // repeat delivery
        XCTAssertEqual(timeline.obtainDataSource().nodes.map(\.main), ["009"])
        XCTAssertEqual(timeline.obtainPatches(after: nil).filter(\.revealsHead).count, 1)
        XCTAssertTrue(source.timeline(for: .local).obtainDataSource().rows.isEmpty)
        XCTAssertTrue(other.timeline.obtainDataSource().rows.isEmpty)
        XCTAssertTrue(timeline.coverage.segments.isEmpty)
        XCTAssertTrue(timeline.requestIR.isEmpty)
        XCTAssertNil(timeline.tailCursor(throughPatch: nil, userInitiated: true))
    }

    @MainActor
    func testEligibilityFollowsCanonicalVisibilityAndVerifiedFeedAccess() throws {
        let source = try makeSource("author")
        func eligible(_ endpoint: TimelineSource.Endpoint, _ visibility: String, read: Bool = true, extra: [String: Any] = [:], replyOrRenote: Bool = false) throws -> Bool {
            let timeline = source.timeline(for: endpoint)
            timeline.hasSuccessfulFeedRead = read
            let wire = try XCTUnwrap(response(source, id: "009", changes: extra.merging(["visibility": visibility]) { a, _ in a }).result)
            return timeline.canInsertConfirmedPost(wire, owner: source.receipt.accountId, requestedReplyOrRenote: replyOrRenote)
        }
        for endpoint in TimelineSource.Endpoint.allCases {
            XCTAssertTrue(try eligible(endpoint, "public"))
            XCTAssertEqual(try eligible(endpoint, "public", read: false), endpoint == .home)
            for visibility in ["home", "followers"] {
                XCTAssertEqual(try eligible(endpoint, visibility), endpoint == .home || endpoint == .hybrid)
            }
            for visibility in ["specified", "unknown"] { XCTAssertFalse(try eligible(endpoint, visibility)) }
            for fields: [String: Any] in [["replyId": "001"], ["renoteId": "001"], ["channelId": "x"], ["isHidden": true], ["visibleUserIds": ["other"]]] {
                XCTAssertFalse(try eligible(endpoint, "public", extra: fields))
            }
            XCTAssertFalse(try eligible(endpoint, "public", replyOrRenote: true))
        }
    }

    @MainActor
    func testErrorOrMalformedEnvelopeDoesNotProduceAReceipt() throws {
        let source = try makeSource("author")
        for invalid in ["{}", "[]", "{\"createdNote\":42}", "{\"createdNote\":{}}", "{\"error\":{}}"] {
            XCTAssertNil(source.network.decodeNoteCreateResponse(Data(invalid.utf8)))
        }
        XCTAssertTrue(source.timeline.obtainDataSource().rows.isEmpty)
    }

    @MainActor
    func testRefreshRacingCreateAdoptsRowWithoutLosingAnchorOrMovingCursorsEarly() throws {
        let source = try makeSource("author")
        let timeline = source.timeline
        let old = node("003")
        applyFetch(timeline, kind: .insert, ids: ["003", "002"], rows: [.note(old)])
        let before = timeline.obtainDataSource()
        let lineage = timeline.tailLineage
        let result = try response(source, id: "009")
        XCTAssertNotNil(source.persistCreatedNote(result))
        XCTAssertTrue(timeline.insertConfirmedPost(try XCTUnwrap(result.result)))
        let head = try XCTUnwrap(timeline.obtainDataSource().nodes.first)
        XCTAssertEqual(timeline.coverage.segments, [["003", "002"]])
        XCTAssertEqual(timeline.tailLineage, lineage)
        XCTAssertEqual(timeline.tailCursor(throughPatch: nil, userInitiated: true), "002")
        XCTAssertEqual(timeline.requestIR, ["003", "002"])
        // A refresh started from `before` returns newer notes as well as the create.
        applyFetch(timeline, kind: .insert, ids: ["010", "009", "008"], rows: [.note(node("010")), .note(node("009")), .note(node("008"))])
        let final = timeline.obtainDataSource()
        XCTAssertEqual(final.nodes.map(\.main), ["010", "009", "008", "003"])
        XCTAssertTrue(final.nodes[1] === head)
        XCTAssertTrue(final.nodes.last === before.nodes.first)
        let replay = timeline.obtainPatches(after: before.orderEqualAndBefore).reduce(before.rows) { $1.applying(to: $0) }
        XCTAssertEqual(TimelineSource.DataSource(orderEqualAndBefore: final.orderEqualAndBefore, rows: replay).nodes.map(\.presentationID), final.nodes.map(\.presentationID))
        XCTAssertEqual(timeline.requestIR, ["010", "009", "008", "003", "002"])
        XCTAssertTrue(timeline.insertConfirmedPost(try XCTUnwrap(result.result))) // REST first / later duplicate ack
        XCTAssertEqual(timeline.obtainDataSource().nodes.count, 4)
    }

    @MainActor
    func testGapFillUsesOriginalSeamAndAdoptsPreviouslyInsertedPost() throws {
        let source = try makeSource("author")
        let timeline = source.timeline
        applyFetch(timeline, kind: .insert, ids: ["003", "002"], rows: [.note(node("003"))])
        let result = try response(source, id: "009")
        XCTAssertNotNil(source.persistCreatedNote(result))
        XCTAssertTrue(timeline.insertConfirmedPost(try XCTUnwrap(result.result)))
        let head = try XCTUnwrap(timeline.obtainDataSource().nodes.first)
        let gap = TimelineSource.Gap(id: UUID(), state: .ready)
        applyFetch(timeline, kind: .insert, ids: ["012", "011"], rows: [.note(node("012")), .gap(gap)], gapID: gap.id)
        XCTAssertEqual(timeline.coverage.segments, [["012", "011"], ["003", "002"]])
        XCTAssertEqual(timeline.requestIR, ["012", "011"])
        applyFetch(timeline, kind: .splice(gapID: gap.id), ids: ["010", "009"], rows: [.note(node("010")), .note(node("009"))])
        let final = timeline.obtainDataSource()
        XCTAssertEqual(final.nodes.map(\.main), ["012", "010", "009", "003"])
        XCTAssertTrue(final.nodes[2] === head)
        XCTAssertTrue(timeline.coverage.gapIDs.isEmpty)
        XCTAssertEqual(timeline.tailCursor(throughPatch: nil, userInitiated: true), "002")
    }

    @MainActor
    private func makeSource(_ author: String) throws -> Source {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        let receipt = LoginChallengeReceipt(accountId: author, username: author, host: "example.invalid", token: "offline", challenge: "offline")
        return Source(withLoginChallengeRecipe: receipt, baseEndpoint: try XCTUnwrap(URL(string: "https://example.invalid")), storageLocation: root, startsRequests: false)
    }

    private func response(_ source: Source, id: String, changes: [String: Any] = [:]) throws -> Network.NoteFetchResult<NMNote?> {
        let wire: [String: Any] = [
            "id": id, "createdAt": "2026-11-29T00:00:00.000Z", "userId": "author",
            "user": ["id": "author", "username": "author", "host": NSNull()],
            "text": "Canonical text", "cw": "Canonical CW", "visibility": "public", "localOnly": false,
        ]
        let data = try JSONSerialization.data(withJSONObject: ["createdNote": wire.merging(changes) { _, new in new }])
        return try XCTUnwrap(source.network.decodeNoteCreateResponse(data))
    }

    private func node(_ id: NoteID) -> NoteNode { .init(main: id, incompleteHeader: nil, replies: []) }

    private func applyFetch(_ timeline: TimelineSource, kind: TimelineSource.PatchKind, ids: [NoteID], rows: [TimelineSource.Row], gapID: UUID? = nil) {
        timeline.beginTransaction { order in
            if case let .splice(id) = kind, let index = timeline.coverage.gapIDs.firstIndex(of: id) {
                timeline.coverage.fill(at: index, with: ids, connected: true)
            } else {
                timeline.coverage.prepend(ids, gapID: gapID)
            }
            timeline.saveContiguousCache()
            _ = timeline.appendFetchedPatch(kind: kind, order: order, rows: rows, rawIDs: ids)
        }
    }
}
