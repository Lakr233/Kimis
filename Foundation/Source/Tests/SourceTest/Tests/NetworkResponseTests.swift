import Combine
import Foundation
@testable import Network
import XCTest

final class NetworkResponseTests: XCTestCase {
    // ApiCallService and RateLimiterService in Misskey 2026.11.0.
    private let rateLimit = """
    {"error":{"id":"d5826d14-3982-4d2e-8011-b9e9f02499ef","code":"RATE_LIMIT_EXCEEDED","kind":"client",
    "message":"Rate limit exceeded. Please try again later.","info":{"total":10,"remaining":0,"reset":1800000000,"resetMs":1800000000000}}}
    """

    private let invalidParam = """
    {"error":{"id":"3d81ceae-475f-4600-b2a8-2bc116157532","code":"INVALID_PARAM","kind":"client",
    "message":"Invalid param.","info":{"param":"#/properties/limit/type","reason":"must be integer"}}}
    """

    func testTimelinePageKeepsTopLevelRawIDsEvenWhenContentsCannotDecode() throws {
        let url = try XCTUnwrap(URL(string: "https://example.invalid"))
        let network = Network(base: url, credential: "")
        let json = Data(#"[{"id":"009","reply":{"id":"001"}},{"id":"008"},{"text":"bad"},{"id":"007"}]"#.utf8)
        let page = try XCTUnwrap(network.decodeTimelineResponse(json))
        XCTAssertEqual(page.rawIDs, ["009", "008", nil, "007"])
        XCTAssertTrue(page.notes.result.isEmpty)
        XCTAssertEqual(try XCTUnwrap(network.decodeTimelineResponse(Data("[]".utf8))).rawIDs, [])
        XCTAssertNil(network.decodeTimelineResponse(Data("{}".utf8)))
    }

    func testSilentGapRequestDoesNotEmitGlobalError() throws {
        let result = try perform(status: 429, body: rateLimit, reportErrors: false)
        XCTAssertTrue(result.bodies.isEmpty)
        XCTAssertTrue(result.errors.isEmpty)
    }

    func testSuccessfulResponseDeliversBody() throws {
        let body = "{\"id\":\"note\"}"
        let result = try perform(status: 200, body: body)
        XCTAssertEqual(result.bodies, [Data(body.utf8)])
        XCTAssertTrue(result.errors.isEmpty)
    }

    func testNoContentStillCompletesSuccessfully() throws {
        let result = try perform(status: 204)
        XCTAssertEqual(result.bodies, [Data()])
        XCTAssertTrue(result.errors.isEmpty)
    }

    func testValidationErrorKeepsReasonAndParameter() throws {
        let result = try perform(status: 400, body: invalidParam)
        XCTAssertTrue(result.bodies.isEmpty)
        XCTAssertEqual(result.errors, ["must be integer #/properties/limit/type"])
    }

    func testRateLimitDetailsDoNotPreventDecodingEnvelope() throws {
        let envelope = try JSONDecoder().decode(NMError.self, from: Data(rateLimit.utf8))
        XCTAssertEqual(envelope.error.code, "RATE_LIMIT_EXCEEDED")
        XCTAssertEqual(envelope.errorMessage, "Rate limit exceeded. Please try again later.")

        let result = try perform(status: 429, body: rateLimit)
        XCTAssertTrue(result.bodies.isEmpty)
        XCTAssertEqual(result.errors, [envelope.errorMessage])
    }

    func testNonMisskeyHTTPFailuresReportStatusAndDoNotDeliverBody() throws {
        for (status, body) in [(502, "<html>Bad gateway</html>"), (503, nil), (404, "{\"id\":\"note\"}")] {
            let result = try perform(status: status, body: body)
            XCTAssertTrue(result.bodies.isEmpty)
            XCTAssertEqual(result.errors, ["HTTP \(status): \(HTTPURLResponse.localizedString(forStatusCode: status))"])
        }
    }

    func testLegacyErrorEnvelopeIsStillRecognizedOn200() throws {
        let result = try perform(status: 200, body: invalidParam)
        XCTAssertTrue(result.bodies.isEmpty)
        XCTAssertEqual(result.errors, ["must be integer #/properties/limit/type"])
    }

    func testTransportErrorIsReportedButTimeoutStaysMuted() throws {
        let error = URLError(.notConnectedToInternet)
        let offline = try perform(transportError: error)
        XCTAssertTrue(offline.bodies.isEmpty)
        XCTAssertEqual(offline.errors, [error.localizedDescription])

        let timeout = try perform(transportError: URLError(.timedOut))
        XCTAssertTrue(timeout.bodies.isEmpty)
        XCTAssertTrue(timeout.errors.isEmpty)
    }

    private func perform(
        status: Int = 200,
        body: String? = nil,
        transportError: URLError? = nil,
        reportErrors: Bool = true,
    ) throws -> (bodies: [Data], errors: [String]) {
        let url = try XCTUnwrap(URL(string: "https://example.invalid/api/notes/show"))
        let network = Network(base: url, credential: "")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ResponseStub.self]
        let session = URLSession(configuration: configuration)
        var request = URLRequest(url: url)
        request.setValue(String(status), forHTTPHeaderField: "X-Test-Status")
        request.setValue(body.map { Data($0.utf8).base64EncodedString() }, forHTTPHeaderField: "X-Test-Body")
        request.setValue(transportError.map { String($0.code.rawValue) }, forHTTPHeaderField: "X-Test-Error")

        var bodies: [Data] = []
        var errors: [String] = []
        let subscription = network.errorMessage.sink { errors.append($0) }
        defer { subscription.cancel() }
        network.makeRequest(with: request, with: session, reportErrors: reportErrors) { bodies.append($0) }
        return (bodies, errors)
    }
}

private final class ResponseStub: URLProtocol {
    // The request carries the fixture so tests need no shared mutable stub configuration.
    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if let code = request.value(forHTTPHeaderField: "X-Test-Error") {
            let error: URLError = code == String(URLError.Code.timedOut.rawValue)
                ? URLError(.timedOut) : URLError(.notConnectedToInternet)
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        guard let url = request.url,
              let status = request.value(forHTTPHeaderField: "X-Test-Status").flatMap(Int.init),
              let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if let body = request.value(forHTTPHeaderField: "X-Test-Body").flatMap({ Data(base64Encoded: $0) }) {
            client?.urlProtocol(self, didLoad: body)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
