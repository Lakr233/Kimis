import Foundation
import Module
import ModuleBridge
@testable import Network
import XCTest

// These tests only build requests. They do not log in or send anything.
final class NoteCreateRequestTests: XCTestCase {
    func testPlainNoteOmitsUnsetFields() async throws {
        let body = try await makeBody(Post(text: "Hello", cw: ""))

        XCTAssertEqual(Set(body.keys), ["i", "text", "visibility", "localOnly"])
        XCTAssertEqual(body["text"] as? String, "Hello")
        XCTAssertEqual(body["visibility"] as? String, "public")
        XCTAssertEqual(body["localOnly"] as? Bool, false)
    }

    func testReplyUsesReplyId() async throws {
        let body = try await makeBody(Post(text: "A reply"), replyId: "a1b2c3d4")

        XCTAssertEqual(body["replyId"] as? String, "a1b2c3d4")
        XCTAssertEqual(body["text"] as? String, "A reply")
        XCTAssertNil(body["renoteId"])
        XCTAssertNil(body["visibleUserIds"])
        XCTAssertNil(body["fileIds"])
    }

    func testQuoteUsesRenoteId() async throws {
        let body = try await makeBody(Post(text: "A quote", cw: "Spoilers"), renoteId: "a1b2c3d4")

        XCTAssertEqual(body["renoteId"] as? String, "a1b2c3d4")
        XCTAssertEqual(body["text"] as? String, "A quote")
        XCTAssertEqual(body["cw"] as? String, "Spoilers")
        XCTAssertNil(body["replyId"])
        XCTAssertNil(body["visibleUserIds"])
        XCTAssertNil(body["fileIds"])
    }

    func testRenoteCanOmitText() async throws {
        let body = try await makeBody(Post(), renoteId: "a1b2c3d4")

        XCTAssertEqual(Set(body.keys), ["i", "renoteId", "visibility", "localOnly"])
        XCTAssertEqual(body["renoteId"] as? String, "a1b2c3d4")
    }

    func testSpecifiedVisibilityEncodesRecipientIdsAsAnArray() async throws {
        let body = try await makeBody(Post(
            text: "A private note",
            localOnly: true,
            visibility: .specified,
            visibleUserIds: ["a1b2c3d4", "a1b2c3d5"],
        ))

        XCTAssertEqual(body["visibility"] as? String, "specified")
        XCTAssertEqual(body["visibleUserIds"] as? [String], ["a1b2c3d4", "a1b2c3d5"])
        XCTAssertEqual(body["localOnly"] as? Bool, true)
    }

    func testAttachmentOnlyNoteEncodesFileIdsWithoutText() async throws {
        let attachment = Attachment(
            attachId: "a1b2c3d4",
            name: "image.png",
            user: "a1b2c3d5",
            url: URL(fileURLWithPath: "/image.png"),
            contentType: "image/png",
            contentSize: 1024,
            previewBlurHash: nil,
            preferredWidth: nil,
            preferredHeight: nil,
            isSensitive: false,
        )
        let body = try await makeBody(Post(attachments: [attachment]))

        XCTAssertEqual(body["fileIds"] as? [String], ["a1b2c3d4"])
        XCTAssertNil(body["text"])
        XCTAssertNil(body["mediaIds"])
        XCTAssertNil(body["visibleUserIds"])
    }

    func testPollOnlyNoteOmitsTextAndUnsetExpiry() async throws {
        let body = try await makeBody(Post(poll: .init(choices: ["One", "Two"], multiple: true)))
        let poll = try XCTUnwrap(body["poll"] as? [String: Any])

        XCTAssertEqual(Set(poll.keys), ["choices", "multiple"])
        XCTAssertEqual(poll["choices"] as? [String], ["One", "Two"])
        XCTAssertEqual(poll["multiple"] as? Bool, true)
        XCTAssertNil(body["text"])
        XCTAssertNil(body["fileIds"])
        XCTAssertNil(body["visibleUserIds"])
    }

    func testPollExpiryUsesUnixMilliseconds() async throws {
        let expiry = Date(timeIntervalSince1970: 2_000_000_000.125)
        let body = try await makeBody(Post(poll: .init(expiresAt: expiry, choices: ["One", "Two"])))
        let poll = try XCTUnwrap(body["poll"] as? [String: Any])

        XCTAssertEqual(poll["expiresAt"] as? Int, 2_000_000_000_125)
        XCTAssertNil(poll["expiredAfter"])
    }

    private func makeBody(
        _ post: Post,
        renoteId: String? = nil,
        replyId: String? = nil,
    ) async throws -> [String: Any] {
        let network = Network(base: try XCTUnwrap(URL(string: "https://example.invalid")), credential: "fixture-token")
        let payload = try XCTUnwrap(NMPost.converting(post))
        let request = try XCTUnwrap(network.prepareNoteCreateRequest(with: payload, renoteId: renoteId, replyId: replyId))

        XCTAssertEqual(request.url?.path, "/api/notes/create")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let data = try XCTUnwrap(request.httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(body["i"] as? String, "fixture-token")
        return body
    }
}
