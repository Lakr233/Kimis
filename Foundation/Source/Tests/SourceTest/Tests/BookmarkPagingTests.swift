import Combine
import Foundation
@testable import Network
@testable import Source
import XCTest

final class BookmarkPagingTests: XCTestCase {
    @MainActor
    func testRequestsUseLastFavoriteIDAcrossDuplicateAndUnusablePages() async throws {
        let source = try makeSource([
            .init(untilId: nil, rows: [favorite("favorite-5", note: "note-A"), favorite("favorite-4", note: "note-A")]),
            .init(untilId: "favorite-4", rows: [favorite("favorite-3", note: "note-A")]),
            .init(untilId: "favorite-3", rows: [favorite("favorite-2", note: "note-B"), favorite("favorite-1", note: nil)]),
            .init(untilId: "favorite-1", rows: [favorite("favorite-0", note: nil)]),
            .init(untilId: "favorite-0", rows: [favorite("favorite-older", note: "note-C")]),
        ])
        source.properties.setProperty(toKey: .bookmark, withObject: ["cached-note"])
        source.bookmark = BookmarkSource(context: source)
        XCTAssertEqual(source.bookmark.dataSource, ["cached-note"])

        for ids in [["note-A"], ["note-A"], ["note-A", "note-B"], ["note-A", "note-B"], ["note-A", "note-B", "note-C"]] {
            await update(source.bookmark)
            XCTAssertEqual(source.bookmark.dataSource, ids)
        }
    }

    @MainActor
    func testFailedRequestsKeepNotesAndCursorButEmptyReloadClearsThem() async throws {
        let source = try makeSource([
            .init(untilId: nil, rows: [favorite("favorite-2", note: "note-A")]),
            .init(untilId: nil, rows: [], status: 503),
            .init(untilId: "favorite-2", rows: [["note": NSNull()]]),
            .init(untilId: "favorite-2", rows: []),
            .init(untilId: nil, rows: []),
            .init(untilId: nil, rows: [favorite("favorite-1", note: "note-B")]),
        ])
        await update(source.bookmark, reload: true)
        XCTAssertEqual(source.bookmark.dataSource, ["note-A"])
        await update(source.bookmark, reload: true)
        XCTAssertEqual(source.bookmark.dataSource, ["note-A"])
        await update(source.bookmark)
        XCTAssertEqual(source.bookmark.dataSource, ["note-A"])
        XCTAssertLessThan(source.bookmark.throttle.timeIntervalSinceNow, 5)
        await update(source.bookmark)
        XCTAssertEqual(source.bookmark.dataSource, ["note-A"])
        XCTAssertGreaterThan(source.bookmark.throttle.timeIntervalSinceNow, 5)
        await update(source.bookmark, reload: true)
        XCTAssertTrue(source.bookmark.dataSource.isEmpty)
        await update(source.bookmark)
        XCTAssertEqual(source.bookmark.dataSource, ["note-B"])
    }

    @MainActor
    private func update(_ bookmark: BookmarkSource, reload: Bool = false) async {
        let finished = expectation(description: "Bookmark request finished")
        let subscription = bookmark.$updating.dropFirst(2).first().sink { updating in
            XCTAssertFalse(updating)
            finished.fulfill()
        }
        bookmark.throttle = .distantPast
        if reload {
            bookmark.reloadBookmark()
        } else {
            bookmark.fetchMoreBookmark()
        }
        await fulfillment(of: [finished], timeout: 5)
        subscription.cancel()
    }

    @MainActor
    private func makeSource(_ replies: [FavoriteStub.Reply]) throws -> Source {
        let host = "favorites-fixture.invalid"
        let url = try XCTUnwrap(URL(string: "https://\(host)"))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        FavoriteStub.replies = replies
        addTeardownBlock {
            XCTAssertTrue(FavoriteStub.replies.isEmpty, "Expected every fixture request to be sent")
            FavoriteStub.replies = []
            try FileManager.default.removeItem(at: root)
        }
        let receipt = LoginChallengeReceipt(accountId: "reader", username: "reader", host: host, token: "fixture-token", challenge: "fixture")
        let source = Source(withLoginChallengeRecipe: receipt, baseEndpoint: url, storageLocation: root, startsRequests: false)
        source.network.makeRequestSession = {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [FavoriteStub.self]
            return URLSession(configuration: configuration)
        }
        return source
    }

    private func favorite(_ id: String, note: String?) -> [String: Any] {
        let createdAt = "2026-11-29T00:00:00.000Z"
        guard let note else { return ["id": id, "createdAt": createdAt, "noteId": "unusable-note", "note": NSNull()] }
        return ["id": id, "createdAt": createdAt, "noteId": note, "note": [
            "id": note, "createdAt": createdAt, "userId": "author", "text": "Fixture note", "visibility": "public",
            "user": ["id": "author", "username": "author"],
        ]]
    }
}

private final class FavoriteStub: URLProtocol {
    struct Reply {
        let untilId: String?
        let rows: [[String: Any]]
        var status = 200
    }

    // BookmarkSource sends one request at a time; the test awaits each completion.
    static var replies: [Reply] = []

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "favorites-fixture.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, "/api/i/favorites")
            let data = try request.httpBody ?? readBodyStream()
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(body["i"] as? String, "fixture-token")
            XCTAssertEqual(body["limit"] as? Int, 20)
            let reply = try XCTUnwrap(Self.replies.first, "Unexpected favorites request")
            Self.replies.removeFirst()
            XCTAssertEqual(body["untilId"] as? String, reply.untilId)
            let url = try XCTUnwrap(request.url)
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: nil, headerFields: nil))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: try JSONSerialization.data(withJSONObject: reply.rows))
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            XCTFail("Could not serve favorites fixture: \(error)")
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    private func readBodyStream() throws -> Data {
        let stream = try XCTUnwrap(request.httpBodyStream)
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count == 0 { return data }
            if count < 0 { throw stream.streamError ?? URLError(.cannotDecodeContentData) }
            data.append(contentsOf: buffer.prefix(count))
        }
    }
}
