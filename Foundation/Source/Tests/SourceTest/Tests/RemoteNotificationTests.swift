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

    func testListOnlyGroupsConsecutiveEntriesWithinFiveMinutesOfNewest() {
        let raw = [
            event("first", .reaction, note: "a", at: 1000),
            event("at-boundary", .reaction, note: "a", at: 700),
            event("out-of-window", .reaction, note: "a", at: 699),
            event("other-note", .reaction, note: "b", at: 698),
            event("back-to-a", .reaction, note: "a", at: 697),
            event("separate-kind", .quote, note: "a", at: 696),
            event("after-interruption", .reaction, note: "a", at: 695),
            event("unknown-target", .reaction, at: 694),
            event("also-unknown-target", .reaction, at: 693),
            event("server-grouped", .groupedReaction, note: "a", at: 692),
        ]
        let rows = RemoteNotification.listRows(from: raw)
        XCTAssertEqual(rows.map(\.count), [2, 1, 1, 1, 1, 1, 1, 1, 1])
        XCTAssertEqual(rows.flatMap { [$0.leading] + $0.following }, raw)
        XCTAssertEqual(rows.first?.leading.targetNoteId, "a")
        XCTAssertEqual(rows.last?.leading.notificationId, raw.last?.notificationId)
    }

    func testGroupedReadStateUsesNewestAndDoesNotAlterMembers() throws {
        let newest = event("new", .reaction, note: "a", at: 120)
        let older = event("old", .reaction, note: "a", at: 60)
        let row = try XCTUnwrap(RemoteNotification.listRows(from: [newest, older]).first)
        XCTAssertFalse(row.isRead(beforeOrAt: Date(timeIntervalSince1970: 119)))
        XCTAssertTrue(row.isRead(beforeOrAt: Date(timeIntervalSince1970: 120)))
        XCTAssertEqual(row.following, [older])
        XCTAssertEqual(RemoteNotification.listRows(from: [older, newest]).map(\.count), [1, 1])
    }

    func testRenotesGroupByOriginalButKeepNewestWrapperAction() throws {
        let fields = #", "note":{"id":"new-wrapper", "createdAt":"2026-11-27T12:00:00.000Z", "userId":"author", "user":{"id":"author", "username":"author"}, "renoteId":"original"}"#
        let lead = try convert("renote", fields: fields)
        let time = lead.createdAt.timeIntervalSince1970
        let older = event("old", .renote, note: "old-wrapper", at: time - 30)
        let different = event("different", .renote, note: "different-wrapper", renoted: "another-original", at: time - 40)
        let unknownA = event("unknown-a", .renote, note: "unknown-wrapper-a", at: time - 50)
        let unknownB = event("unknown-b", .renote, note: "unknown-wrapper-b", at: time - 60)

        let persisted = try JSONDecoder().decode(RemoteNotification.self, from: JSONEncoder().encode(lead))
        XCTAssertEqual(persisted.renotedNoteId, "original")
        XCTAssertEqual(persisted.targetNoteId, "new-wrapper")
        let rows = RemoteNotification.listRows(from: [persisted, older, different, unknownA, unknownB]) {
            $0 == "old-wrapper" ? "original" : nil
        }
        XCTAssertEqual(rows.map(\.count), [2, 1, 1, 1])
        XCTAssertEqual(rows.first?.leading.targetNoteId, "new-wrapper")
        XCTAssertEqual(rows.first?.following.first?.targetNoteId, "old-wrapper")
    }

    private func event(
        _ id: String, _ kind: RemoteNotification.Kind, note: String? = nil, renoted: String? = nil, at time: TimeInterval,
    ) -> RemoteNotification {
        RemoteNotification(notificationId: id, createdAt: Date(timeIntervalSince1970: time), type: kind,
                           userId: "user-\(id)", noteId: note, renotedNoteId: renoted)
    }

    private func convert(_ kind: String, fields: String = "") throws -> RemoteNotification {
        let data = Data(#"{"id":"notification","createdAt":"2026-11-27T12:00:00.000Z","type":"\#(kind)"\#(fields)}"#.utf8)
        let notification = try JSONDecoder().decode(NMNotification.self, from: data)
        return try XCTUnwrap(RemoteNotification.converting(notification))
    }
}
