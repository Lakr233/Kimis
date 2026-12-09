import Foundation
@testable import Source
import SQLite
import Storage
import XCTest

final class LocalSearchTests: XCTestCase {
    @MainActor
    func testIndexSyncOnWriteUpdateAndDelete() async throws {
        let (source, _) = try makeSource()
        await source.waitForLocalSearchBackfill()

        let alice = User(userId: "u1", name: "Alice Wonder", username: "alice", host: "misskey.io")
        source.users.write(alice)
        let note = Note(
            noteId: "n1",
            date: Date(timeIntervalSince1970: 1000),
            text: "Hello Misskey world",
            visibility: "public",
            userId: "u1",
            tags: ["misskey"]
        )
        source.notes.write(note)

        var res = try await source.searchLocal(query: "alice")
        XCTAssertEqual(res.users.map(\.id), ["u1"])
        XCTAssertEqual(res.users.first?.subtitle, "@alice@misskey.io")

        res = try await source.searchLocal(query: "Misskey")
        XCTAssertEqual(res.notes.map(\.id), ["n1"])
        XCTAssertEqual(res.notes.first?.name, "Alice Wonder")
        XCTAssertEqual(res.notes.first?.subtitle, "Hello Misskey world")

        // Update note text & user display name
        let updatedAlice = User(userId: "u1", name: "Alicia Renamed", username: "alice", host: "misskey.io")
        source.users.write(updatedAlice)
        let updatedNote = Note(
            noteId: "n1",
            date: Date(timeIntervalSince1970: 1000),
            text: "Completely different topic",
            visibility: "public",
            userId: "u1"
        )
        source.notes.write(updatedNote)

        let oldMisskey = try await source.searchLocalNotes(query: "Misskey")
        XCTAssertTrue(oldMisskey.isEmpty)
        let newTopic = try await source.searchLocalNotes(query: "different")
        XCTAssertEqual(newTopic.map(\.id), ["n1"])
        XCTAssertEqual(newTopic.first?.name, "Alicia Renamed")

        // Delete note & user
        source.notes.delete("n1")
        source.users.delete("u1")
        let afterDelete = try await source.searchLocal(query: "different")
        XCTAssertTrue(afterDelete.notes.isEmpty)
        let userAfterDelete = try await source.searchLocalUsers(query: "alice")
        XCTAssertTrue(userAfterDelete.isEmpty)
    }

    @MainActor
    func testBackfillOfPreExistingKVRowsIsCompleteAndIdempotent() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }

        let receipt = LoginChallengeReceipt(
            accountId: "me",
            username: "me",
            host: "example.invalid",
            token: "offline",
            challenge: "offline"
        )
        let storeRoot = Source.storeRoot(forReceipt: receipt, atRoot: root)
        try FileManager.default.createDirectory(at: storeRoot, withIntermediateDirectories: true)

        // Seed legacy main.db with ONLY kv_note and kv_user (no search_notes / search_users / search_meta)
        do {
            let legacyDB = try Connection(storeRoot.appendingPathComponent("main.db").path)
            let notesKV = KVStorage(dbConnection: legacyDB, validating: Note(noteId: "__v__"), updating: nil)
            let usersKV = KVStorage(dbConnection: legacyDB, validating: User(userId: "__v__"), updating: nil)

            usersKV.write(User(userId: "u_old", name: "老朋友", username: "oldfriend", host: "legacy.example"))
            notesKV.write(Note(
                noteId: "n_old_1",
                date: Date(timeIntervalSince1970: 500),
                text: "这是一条旧的中文帖子",
                visibility: "public",
                userId: "u_old",
                tags: ["怀旧"]
            ))
            notesKV.write(Note(
                noteId: "n_old_renote",
                date: Date(timeIntervalSince1970: 600),
                text: "",
                visibility: "public",
                userId: "u_old",
                renoteId: "n_old_1"
            ))
        }

        // First open triggers background backfill; querying immediately waits cleanly on backfill
        let source1 = Source(
            withLoginChallengeRecipe: receipt,
            baseEndpoint: try XCTUnwrap(URL(string: "https://example.invalid")),
            storageLocation: root,
            startsRequests: false
        )

        let hits1 = try await source1.searchLocal(query: "旧")
        XCTAssertEqual(hits1.notes.map(\.id), ["n_old_1"])
        let userHits1 = try await source1.searchLocalUsers(query: "老")
        XCTAssertEqual(userHits1.map(\.id), ["u_old"])

        // Verify backfill_version recorded and re-open is idempotent
        let version = try source1.database.scalar("SELECT value FROM search_meta WHERE key = 'backfill_version'") as? String
        XCTAssertEqual(version, "1")

        let source2 = Source(
            withLoginChallengeRecipe: receipt,
            baseEndpoint: try XCTUnwrap(URL(string: "https://example.invalid")),
            storageLocation: root,
            startsRequests: false
        )
        let hits2 = try await source2.searchLocal(query: "怀旧")
        XCTAssertEqual(hits2.notes.map(\.id), ["n_old_1"])
    }

    @MainActor
    func testCJK1Char2CharCaseInsensitiveAndWildcardLiteralQueries() async throws {
        let (source, _) = try makeSource()
        await source.waitForLocalSearchBackfill()

        source.users.write(User(userId: "u1", name: "猫猫开发者", username: "neko_dev", host: "misskey.io"))
        source.notes.write(Note(
            noteId: "n_cjk",
            date: Date(timeIntervalSince1970: 100),
            text: "今天在咖啡馆写 SwiftUI 代码",
            visibility: "public",
            userId: "u1"
        ))
        source.notes.write(Note(
            noteId: "n_special",
            date: Date(timeIntervalSince1970: 200),
            text: "Progress 100% done_now \\escaped Café",
            visibility: "public",
            userId: "u1"
        ))
        source.notes.write(Note(
            noteId: "n_plain",
            date: Date(timeIntervalSince1970: 300),
            text: "Progress 1000 doneXnow plain",
            visibility: "public",
            userId: "u1"
        ))

        // 1-char CJK
        let cjkNote1 = try await source.searchLocalNotes(query: "猫")
        XCTAssertEqual(cjkNote1.count, 0)
        let cjkUser1 = try await source.searchLocalUsers(query: "猫")
        XCTAssertEqual(cjkUser1.map(\.id), ["u1"])
        let cjkNote2 = try await source.searchLocalNotes(query: "咖")
        XCTAssertEqual(cjkNote2.map(\.id), ["n_cjk"])

        // 2-char CJK
        let cjkNote3 = try await source.searchLocalNotes(query: "咖啡")
        XCTAssertEqual(cjkNote3.map(\.id), ["n_cjk"])

        // ASCII case-insensitive & Unicode case-insensitive
        let asciiCase = try await source.searchLocalNotes(query: "swiftui")
        XCTAssertEqual(asciiCase.map(\.id), ["n_cjk"])
        let unicodeCase = try await source.searchLocalNotes(query: "café")
        XCTAssertEqual(unicodeCase.map(\.id), ["n_special"])

        // SQL LIKE wildcards %, _, \ must match literally, not as wildcards
        let pct = try await source.searchLocalNotes(query: "100%")
        XCTAssertEqual(pct.map(\.id), ["n_special"])
        let underscore = try await source.searchLocalNotes(query: "done_now")
        XCTAssertEqual(underscore.map(\.id), ["n_special"])
        let backslash = try await source.searchLocalNotes(query: "\\escaped")
        XCTAssertEqual(backslash.map(\.id), ["n_special"])
    }

    @MainActor
    func testUserRankingAndHandleMatching() async throws {
        let (source, _) = try makeSource()
        await source.waitForLocalSearchBackfill()

        source.users.write(User(userId: "u_sub", name: "Super Bob", username: "the_alice_fan", host: "misskey.io"))
        source.users.write(User(userId: "u_host", name: "Charlie", username: "charlie", host: "alice.social"))
        source.users.write(User(userId: "u_prefix_name", name: "Alice Display", username: "zzz", host: "misskey.io"))
        source.users.write(User(userId: "u_prefix_user", name: "Dev", username: "alice_dev", host: "misskey.io"))
        source.users.write(User(userId: "u_exact", name: "Exact Person", username: "alice", host: "misskey.io"))

        let results = try await source.searchLocalUsers(query: "alice")
        let ids = results.map(\.id)
        XCTAssertEqual(ids.count, 5)
        // Exact username first
        XCTAssertEqual(ids[0], "u_exact")
        // Prefix username/name before substring matches
        XCTAssertEqual(Set(ids[1 ... 2]), Set(["u_prefix_user", "u_prefix_name"]))
        XCTAssertEqual(Set(ids[3 ... 4]), Set(["u_sub", "u_host"]))

        // Leading @ stripped for handle/username match
        let atUser = try await source.searchLocalUsers(query: "@alice")
        XCTAssertEqual(atUser.first?.id, "u_exact")
        XCTAssertTrue(atUser.map(\.id).contains("u_prefix_user"))
        XCTAssertTrue(atUser.map(\.id).contains("u_sub"))

        // Full @username@host exact match
        let fullHandle = try await source.searchLocalUsers(query: "@alice@misskey.io")
        XCTAssertEqual(fullHandle.map(\.id), ["u_exact"])

        // Bare "@" must not match all users
        let bareAt = try await source.searchLocalUsers(query: "@")
        XCTAssertTrue(bareAt.isEmpty)
    }

    @MainActor
    func testNotesOrderRenoteFilteringTagsAndCWMasking() async throws {
        let (source, _) = try makeSource()
        await source.waitForLocalSearchBackfill()

        source.users.write(User(userId: "u1", name: "Writer", username: "writer", host: "example.invalid"))

        // Older note
        source.notes.write(Note(
            noteId: "n_old",
            date: Date(timeIntervalSince1970: 100),
            text: "First alpha post",
            visibility: "public",
            userId: "u1",
            tags: ["KimisApp"]
        ))
        // Pure renote shell (must be skipped)
        source.notes.write(Note(
            noteId: "n_just_renote",
            date: Date(timeIntervalSince1970: 500),
            text: "",
            visibility: "public",
            userId: "u1",
            renoteId: "n_old",
            tags: ["KimisApp"]
        ))
        // Quote renote with text (must be included)
        source.notes.write(Note(
            noteId: "n_quote",
            date: Date(timeIntervalSince1970: 300),
            text: "Quoting alpha note",
            visibility: "public",
            userId: "u1",
            renoteId: "n_old"
        ))
        // CW note with non-empty warning
        source.notes.write(Note(
            noteId: "n_cw",
            date: Date(timeIntervalSince1970: 400),
            contentWarning: "Spoiler alert",
            text: "Hidden alpha secret body",
            visibility: "public",
            userId: "u1"
        ))
        // CW note with empty warning string
        source.notes.write(Note(
            noteId: "n_cw_empty",
            date: Date(timeIntervalSince1970: 200),
            contentWarning: "",
            text: "Another alpha secret body",
            visibility: "public",
            userId: "u1"
        ))

        // Ordered by created_at DESC; pure renote skipped
        let alpha = try await source.searchLocalNotes(query: "alpha")
        XCTAssertEqual(alpha.map(\.id), ["n_cw", "n_quote", "n_cw_empty", "n_old"])

        // CW masking: NEVER leak hidden body text
        let cwHit = try XCTUnwrap(alpha.first { $0.id == "n_cw" })
        XCTAssertTrue(cwHit.hasContentWarning)
        XCTAssertEqual(cwHit.subtitle, "Spoiler alert")
        XCTAssertFalse(cwHit.subtitle?.contains("secret") ?? false)

        let cwEmptyHit = try XCTUnwrap(alpha.first { $0.id == "n_cw_empty" })
        XCTAssertTrue(cwEmptyHit.hasContentWarning)
        XCTAssertEqual(cwEmptyHit.subtitle, "")
        XCTAssertFalse(cwEmptyHit.subtitle?.contains("secret") ?? false)

        // Hashtag search strips leading '#' and skips pure renote
        let tagHits = try await source.searchLocalNotes(query: "#kimisapp")
        XCTAssertEqual(tagHits.map(\.id), ["n_old"])

        // Bare "#" must not match all notes
        let bareHash = try await source.searchLocalNotes(query: "#")
        XCTAssertTrue(bareHash.isEmpty)
    }

    @MainActor
    func testMuteFilteringRespectsMutedWordsAndSelfExemption() async throws {
        let (source, _) = try makeSource(accountId: "me")
        await source.waitForLocalSearchBackfill()

        var profile = source.userProfile
        profile.mutedWords = ["spoiler", "bannedUser"]
        source.userProfile = profile

        source.users.write(User(userId: "me", name: "Me", username: "me", host: "example.invalid"))
        source.users.write(User(userId: "u_other", name: "Other", username: "other", host: "example.invalid"))
        source.users.write(User(userId: "u_muted", name: "bannedUser Name", username: "muted", host: "example.invalid"))

        // Own note containing muted word is NOT muted (matches Source._isNoteMuted)
        source.notes.write(Note(
            noteId: "n_mine",
            date: Date(timeIntervalSince1970: 400),
            text: "My own spoiler note",
            visibility: "public",
            userId: "me"
        ))
        // Other's note containing muted word IS muted
        source.notes.write(Note(
            noteId: "n_muted_text",
            date: Date(timeIntervalSince1970: 300),
            text: "Other spoiler note",
            visibility: "public",
            userId: "u_other"
        ))
        // Note by muted author IS muted
        source.notes.write(Note(
            noteId: "n_muted_author",
            date: Date(timeIntervalSince1970: 200),
            text: "Clean text with keyword",
            visibility: "public",
            userId: "u_muted"
        ))
        // Clean note by clean author
        source.notes.write(Note(
            noteId: "n_clean",
            date: Date(timeIntervalSince1970: 100),
            text: "Clean text with keyword",
            visibility: "public",
            userId: "u_other"
        ))

        let spoilerNotes = try await source.searchLocalNotes(query: "spoiler")
        XCTAssertEqual(spoilerNotes.map(\.id), ["n_mine"])

        let keywordNotes = try await source.searchLocalNotes(query: "keyword")
        XCTAssertEqual(keywordNotes.map(\.id), ["n_clean"])

        let mutedUsers = try await source.searchLocalUsers(query: "bannedUser")
        XCTAssertTrue(mutedUsers.isEmpty)
    }

    func testMergeDeduplicatesPreservesOrderAndRefreshesMetadata() {
        let local1 = SearchHit(id: "1", name: "Old Name 1", subtitle: "local 1", avatarURL: nil, avatarBlurHash: nil)
        let local2 = SearchHit(id: "2", name: "Local 2", subtitle: "local 2", avatarURL: nil, avatarBlurHash: nil)
        let online1Fresh = SearchHit(id: "1", name: "Fresh Name 1", subtitle: "online 1", avatarURL: "https://a/1.png", avatarBlurHash: nil)
        let online3 = SearchHit(id: "3", name: "Online 3", subtitle: "online 3", avatarURL: nil, avatarBlurHash: nil)
        let online3Dup = SearchHit(id: "3", name: "Online 3 Dup", subtitle: "dup", avatarURL: nil, avatarBlurHash: nil)

        let merged = SearchHit.merge(existing: [local1, local2], incoming: [online3, online1Fresh, online3Dup])
        // Local order preserved: id 1 stays at index 0, id 2 stays at index 1, new id 3 appended at index 2
        XCTAssertEqual(merged.hits.map(\.id), ["1", "2", "3"])
        XCTAssertEqual(merged.addedCount, 1)
        // Fresh online metadata applied in place for id 1
        XCTAssertEqual(merged.hits[0].name, "Fresh Name 1")
        XCTAssertEqual(merged.hits[0].avatarURL, "https://a/1.png")
        XCTAssertEqual(merged.hits[1].name, "Local 2")

        // When preferIncomingMetadata == false, existing fresher metadata is kept
        let mergedKeepExisting = SearchHit.merge(existing: [online1Fresh], incoming: [local1, local2], preferIncomingMetadata: false)
        XCTAssertEqual(mergedKeepExisting.hits.map(\.id), ["1", "2"])
        XCTAssertEqual(mergedKeepExisting.hits[0].name, "Fresh Name 1")
        XCTAssertEqual(mergedKeepExisting.addedCount, 1)
    }

    @MainActor
    func testWALConcurrentWritesAndReadsDoNotDeadlockOrFail() async throws {
        let (source, _) = try makeSource()
        await source.waitForLocalSearchBackfill()

        let journalMode = try source.database.scalar("PRAGMA journal_mode;") as? String
        XCTAssertEqual(journalMode?.lowercased(), "wal")

        source.users.write(User(userId: "u0", name: "Concurrent User", username: "concurrent", host: "example.invalid"))

        let writer = Task.detached {
            for i in 0 ..< 120 {
                let user = User(userId: "u_\(i % 20)", name: "User \(i)", username: "user\(i % 20)", host: "example.invalid")
                source.users.write(user)
                let note = Note(
                    noteId: "n_\(i)",
                    date: Date(timeIntervalSince1970: TimeInterval(1000 + i)),
                    text: "Concurrent benchmark note number \(i)",
                    visibility: "public",
                    userId: "u0"
                )
                source.notes.write(note)
                if i % 15 == 0, i > 0 {
                    source.notes.delete("n_\(i - 1)")
                }
            }
        }

        let reader = Task.detached { () throws -> Int in
            var totalHits = 0
            for i in 0 ..< 80 {
                let query = i % 2 == 0 ? "benchmark" : "user"
                let res = try await source.searchLocal(query: query)
                totalHits += res.notes.count + res.users.count
            }
            return totalHits
        }

        await writer.value
        let readHits = try await reader.value
        XCTAssertGreaterThan(readHits, 0)

        let finalNotes = try await source.searchLocalNotes(query: "benchmark", limit: 200)
        // 120 written minus 7 deleted (i = 15,30,45,60,75,90,105 -> 7 deletions) = 113 notes
        XCTAssertEqual(finalNotes.count, 113)
    }

    @MainActor
    private func makeSource(accountId: String = "me") throws -> (Source, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let receipt = LoginChallengeReceipt(
            accountId: accountId,
            username: accountId,
            host: "example.invalid",
            token: "offline",
            challenge: "offline"
        )
        let source = Source(
            withLoginChallengeRecipe: receipt,
            baseEndpoint: try XCTUnwrap(URL(string: "https://example.invalid")),
            storageLocation: root,
            startsRequests: false
        )
        return (source, root)
    }
}
