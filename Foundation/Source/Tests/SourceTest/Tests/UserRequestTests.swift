import Foundation
@testable import Network
import XCTest

final class UserRequestTests: XCTestCase {
    func testUserNotesModesUseSupportedFields() async throws {
        let network = try makeNetwork()
        let modes: [(Network.UserNoteFetchType, [String: Bool])] = [
            (.notes, ["withReplies": false]),
            (.replies, ["withReplies": true]),
            (.attachments, ["withFiles": true]),
        ]
        for (mode, expectedFlags) in modes {
            let request = network.prepareUserNotesRequest(userId: "user123", type: mode)
            XCTAssertEqual(request.url?.path, "/api/users/notes")
            let body = try requestBody(request)
            XCTAssertEqual(body["userId"] as? String, "user123")
            XCTAssertEqual(Set(body.keys), Set(expectedFlags.keys).union(["userId", "i"]))
            for (key, value) in expectedFlags {
                XCTAssertEqual(body[key] as? Bool, value)
            }
        }
    }

    func testUserNotesDateCursorsAreIntegerMilliseconds() async throws {
        let network = try makeNetwork()
        let request = network.prepareUserNotesRequest(
            userId: "user123", type: .notes,
            sinceDate: Date(timeIntervalSince1970: 2_000_000_000.125),
            untilDate: Date(timeIntervalSince1970: 2_000_000_000.875),
        )
        let body = try requestBody(request)
        XCTAssertEqual(body["sinceDate"] as? Int, 2_000_000_000_125)
        XCTAssertEqual(body["untilDate"] as? Int, 2_000_000_000_875)
    }

    func testUsersStateAcceptsAndEncodesOnlyAllAndAlive() async throws {
        let network = try makeNetwork()
        XCTAssertEqual(Set(Network.UsersStateType.allCases.map(\.rawValue)), ["all", "alive"])
        for state in [nil, .all, .alive] as [Network.UsersStateType?] {
            let request = network.prepareUsersRequest(limit: 20, offset: nil, origin: .combined, sort: .createdAtDescending, state: state, hostname: nil)
            XCTAssertEqual(request.url?.path, "/api/users")
            XCTAssertEqual(try requestBody(request)["state"] as? String, state?.rawValue)
        }
    }

    private func makeNetwork() throws -> Network {
        Network(base: try XCTUnwrap(URL(string: "https://example.invalid")), credential: "fixture-token")
    }

    private func requestBody(_ request: URLRequest) throws -> [String: Any] {
        let data = try XCTUnwrap(request.httpBody)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
