import Foundation
@testable import Network
@testable import Source
import XCTest

final class SearchRequestTests: XCTestCase {
    func testUserSearchContractAndUnavailableResponse() throws {
        let network = Network(base: try XCTUnwrap(URL(string: "https://example.invalid")), credential: "fake")
        let request = network.makeAPIRequest(for: .users_search)
        XCTAssertEqual(request.url?.absoluteString, "https://example.invalid/api/users/search")
        XCTAssertEqual(request.httpMethod, "POST")

        let tagRequest = network.makeAPIRequest(for: .notes_search_by_tag)
        XCTAssertEqual(tagRequest.url?.absoluteString, "https://example.invalid/api/notes/search-by-tag")
        XCTAssertEqual(tagRequest.httpMethod, "POST")

        let empty = Data("[]".utf8)
        XCTAssertEqual(try Network.validateSearchResponse(empty, status: 200, target: .notes_search), empty)
        assertError(.unsupported, status: 404, target: .users_search)
        assertError(.unsupported, status: 403, code: "ROLE_PERMISSION_DENIED", target: .users_search)
        assertError(.unsupported, status: 500, code: "UNAVAILABLE", target: .notes_search)
    }

    func testExactUserMissIsNotAnEndpointFailure() {
        assertError(.notFound, status: 404, code: "NO_SUCH_USER", target: .user_show)
        assertError(.rejected(status: 500), status: 500, code: "FAILED_TO_RESOLVE_REMOTE_USER", target: .user_show)
        assertError(.unsupported, status: 404, target: .user_show)
    }

    func testRateLimitServerErrorAndRedirectAreFailures() {
        assertError(.rejected(status: 429), status: 429, code: "RATE_LIMIT_EXCEEDED", target: .users_search)
        assertError(.rejected(status: 503), status: 503, target: .notes_search)
        assertError(.rejected(status: 307), status: 307, target: .notes_search)
    }

    func testSearchExcerptNeverUsesHiddenBody() {
        XCTAssertEqual(SearchHit.noteExcerpt(warning: "CW\nwarning", text: "secret", isHidden: false), "CW warning")
        XCTAssertEqual(SearchHit.noteExcerpt(warning: "", text: "secret", isHidden: false), "")
        XCTAssertNil(SearchHit.noteExcerpt(warning: nil, text: "secret", isHidden: true))
        XCTAssertEqual(SearchHit.noteExcerpt(warning: nil, text: "Public\ntext", isHidden: false), "Public text")
    }

    private func assertError(_ expected: SearchRequestError, status: Int, code: String? = nil, target: Network.RequestTarget) {
        let body = code.map { #"{"error":{"code":"\#($0)"}}"# } ?? ""
        XCTAssertThrowsError(try Network.validateSearchResponse(Data(body.utf8), status: status, target: target)) {
            XCTAssertEqual($0 as? SearchRequestError, expected)
        }
    }
}
