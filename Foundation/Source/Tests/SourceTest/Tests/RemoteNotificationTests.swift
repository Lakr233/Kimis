import Foundation
import Module
import ModuleBridge
import NetworkModule
import XCTest

final class RemoteNotificationTests: XCTestCase {
    func testPinnedMisskeyTypesAndLegacyTypesSurviveConversionAndCache() throws {
        let wireKinds = [
            "note", "follow", "mention", "reply", "renote", "quote", "reaction", "pollEnded",
            "scheduledNotePosted", "scheduledNotePostFailed", "receiveFollowRequest", "followRequestAccepted",
            "roleAssigned", "chatRoomInvitationReceived", "achievementEarned", "exportCompleted", "login",
            "createToken", "app", "test", "reaction:grouped", "renote:grouped", "pollVote", "groupInvited",
        ]
        let rows = try wireKinds.map { try convert($0) }
        XCTAssertEqual(rows.map(\.type.rawValue), wireKinds)
        XCTAssertEqual(rows.map(\.id), Array(repeating: "notification", count: rows.count))
        XCTAssertTrue(rows.allSatisfy { !$0.isRead })
        XCTAssertEqual(try JSONDecoder().decode([RemoteNotification].self, from: JSONEncoder().encode(rows)), rows)
    }

    func testPackedVariantDetailsAreLiteralAndPersist() throws {
        let cases: [(String, String, RemoteNotification.Details)] = [
            ("app", #", "header":"Fixture app", "body":"[not a link](https://example.invalid) :emoji:", "icon":"https://example.invalid/icon""#,
             .init(title: "Fixture app", body: "[not a link](https://example.invalid) :emoji:")),
            ("roleAssigned", #", "role":{"name":"Fixture role","iconUrl":"https://example.invalid/icon"}"#,
             .init(body: "Fixture role")),
            ("chatRoomInvitationReceived", #", "invitation":{"room":{"name":"Fixture room"},"userId":"invitee"}"#,
             .init(body: "Fixture room")),
            ("achievementEarned", #", "achievement":"firstNote""#, .init(body: "firstNote")),
            ("exportCompleted", #", "exportedEntity":"note", "fileId":"private-file""#, .init(body: "note")),
            ("followRequestAccepted", #", "message":"Fixture message""#, .init(body: "Fixture message")),
        ]
        for (kind, fields, details) in cases {
            let notification = try convert(kind, fields: fields)
            XCTAssertNil(notification.actorId, kind)
            XCTAssertEqual(notification.details, details, kind)
            let cache = try JSONEncoder().encode(notification)
            XCTAssertEqual(try JSONDecoder().decode(RemoteNotification.self, from: cache), notification, kind)
            XCTAssertFalse(String(decoding: cache, as: UTF8.self).contains("private-file"), kind)
        }
    }

    func testOnlyRealNoteAndProfileTargetsAreActionable() throws {
        let note = #", "note":{"id":"post", "createdAt":"2026-11-27T12:00:00.000Z", "userId":"author", "user":{"id":"author", "username":"author"}}"#
        let actor = #", "user":{"id":"actor", "username":"tester"}"#
        let reaction = try convert("reaction", fields: note + actor + #", "reaction":"👍", "isRead":true"#)
        XCTAssertEqual(reaction.actorId, "actor")
        XCTAssertEqual(reaction.targetNoteId, "post")
        XCTAssertEqual(reaction.reaction, "👍")
        XCTAssertTrue(reaction.isRead)
        XCTAssertEqual(try convert("follow", fields: #", "userId":"legacy""#).actorId, "legacy")
        XCTAssertEqual(try convert("note", fields: note + actor).targetNoteId, "post")
        XCTAssertNil(try convert("scheduledNotePosted", fields: note + actor).actorId)
        XCTAssertEqual(try convert("scheduledNotePosted", fields: note).targetNoteId, "post")
        let group = try convert("reaction:grouped", fields: note + actor + #", "reactions":[{"user":{"id":"a"},"reaction":"👍"},{"user":{"id":"a"},"reaction":"✨"},{"user":{"id":"b"},"reaction":"👍"}]"#)
        XCTAssertEqual(group.details?.participantCount, 2)
        XCTAssertNil(group.actorId)
        XCTAssertEqual(group.targetNoteId, "post")
        let renotes = try convert("renote:grouped", fields: note + #", "users":[{"id":"a"}]"#)
        XCTAssertEqual(renotes.details?.participantCount, 1)
        XCTAssertEqual(renotes.targetNoteId, "post")
        let unknown = try convert("futureType", fields: note + actor + #", "body":"do not show", "reaction":"🧪""#)
        XCTAssertEqual(unknown.type, .unknown)
        XCTAssertNil(unknown.actorId)
        XCTAssertNil(unknown.targetNoteId)
        XCTAssertNil(unknown.reaction)
        XCTAssertNil(unknown.details)
    }

    func testNullAndUnexpectedVariantFieldsDoNotDropNotification() throws {
        XCTAssertEqual(try convert("app", fields: #", "header":null, "body":"Fixture", "icon":null"#).details?.body, "Fixture")
        XCTAssertEqual(try convert("roleAssigned", fields: #", "role":{"name":11}"#).type, .roleAssigned)
        XCTAssertNil(try convert("roleAssigned", fields: #", "role":{"name":11}"#).details)
        // The packer doesn't emit the draft described by the schema. Never persist draft text if a fork sends it.
        let failed = try convert("scheduledNotePostFailed", fields: #", "noteDraft":{"text":"private draft"}"#)
        XCTAssertNil(failed.details)
        XCTAssertNil(failed.targetNoteId)
    }

    func testOldCacheAndUnrecognizedCachedKindStillDecode() throws {
        let legacy = Data(#"[{"notificationId":"old","createdAt":0,"isRead":false,"type":"groupInvited","userId":"inviter"},{"notificationId":"future","createdAt":0,"isRead":false,"type":"newKind","userId":"ignored","noteId":"ignored"}]"#.utf8)
        let rows = try JSONDecoder().decode([RemoteNotification].self, from: legacy)
        XCTAssertEqual(rows.map(\.type), [.groupInvited, .unknown])
        XCTAssertNil(rows[0].details)
        XCTAssertEqual(rows[0].actorId, "inviter")
        XCTAssertNil(rows[1].actorId)
        XCTAssertNil(rows[1].targetNoteId)
    }

    private func convert(_ kind: String, fields: String = "") throws -> RemoteNotification {
        let data = Data(#"{"id":"notification","createdAt":"2026-11-27T12:00:00.000Z","type":"\#(kind)"\#(fields)}"#.utf8)
        let notification = try JSONDecoder().decode(NMNotification.self, from: data)
        return try XCTUnwrap(RemoteNotification.converting(notification))
    }
}
