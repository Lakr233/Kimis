#!/usr/bin/env bash
# Run in an uploaded copy containing Source/ and export-fixtures.sh.
set -euo pipefail
export KIMIS_FIXTURE_OUTPUT="$PWD/fixtures.json"
cd Source
cat > Tests/SourceTest/Tests/MisskeyFixtureExportTests.swift <<'SWIFT'
import Foundation
import Module
import ModuleBridge
@testable import Network
import XCTest

final class MisskeyFixtureExportTests: XCTestCase {
    func testExport() async throws {
        let network = Network(base: URL(string: "https://example.invalid")!, credential: "__KIMIS_TOKEN__")
        func encode(_ post: Post, reply: String? = nil, quote: String? = nil) throws -> [String: Any] {
            let payload = try XCTUnwrap(NMPost.converting(post))
            let request = try XCTUnwrap(network.prepareNoteCreateRequest(with: payload, renoteId: quote, replyId: reply))
            XCTAssertEqual(request.url?.path, "/api/notes/create")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
            let body = try XCTUnwrap(request.httpBody)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        }
        let fixtures = try [
            "plain": encode(Post(text: "plain")),
            "reply": encode(Post(text: "reply"), reply: "__KIMIS_NOTE__"),
            "quote": encode(Post(text: "quote", cw: "Spoilers"), quote: "__KIMIS_NOTE__"),
            "specified": encode(Post(text: "specified", localOnly: true, visibility: .specified, visibleUserIds: ["__KIMIS_RECIPIENT__"])),
        ]
        let data = try JSONSerialization.data(withJSONObject: fixtures, options: [.prettyPrinted, .sortedKeys])
        let destination = try XCTUnwrap(ProcessInfo.processInfo.environment["KIMIS_FIXTURE_OUTPUT"])
        try data.write(to: URL(fileURLWithPath: destination), options: .atomic)
    }
}
SWIFT
swift test --jobs 4 --filter MisskeyFixtureExportTests/testExport
