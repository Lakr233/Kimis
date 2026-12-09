import Foundation
import Module
import SQLite
import Storage

public struct LocalSearchResult: Equatable, Sendable {
    public let users: [SearchHit]
    public let notes: [SearchHit]

    public init(users: [SearchHit], notes: [SearchHit]) {
        self.users = users
        self.notes = notes
    }
}

final class LocalSearchIndex {
    private static let currentBackfillVersion = "1"

    private let writerDB: Connection
    private let readDB: Connection
    private let databasePath: String
    private let notesStorage: KVStorage<Note>
    private let usersStorage: KVStorage<User>

    private let searchQueue = DispatchQueue(label: "wiki.qaq.source.local-search.read", qos: .userInitiated)

    private let stateLock = NSLock()
    private var backfillComplete = false
    private var backfillWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var deletedNoteIDsDuringBackfill: Set<String> = []
    private var deletedUserIDsDuringBackfill: Set<String> = []
    private var backfillTask: Task<Void, Never>?

    init(databaseURL: URL, writerDB: Connection, notes: KVStorage<Note>, users: KVStorage<User>) throws {
        self.writerDB = writerDB
        databasePath = databaseURL.path
        notesStorage = notes
        usersStorage = users

        try Self.createTables(on: writerDB)

        let reader = try Connection(databaseURL.path, readonly: true)
        reader.busyTimeout = 5
        readDB = reader

        attachHooks()

        if Self.isBackfillCurrent(on: writerDB) {
            backfillComplete = true
        } else {
            startBackfill()
        }
    }

    deinit {
        backfillTask?.cancel()
        stateLock.lock()
        let waiters = Array(backfillWaiters.values)
        backfillWaiters.removeAll()
        backfillComplete = true
        stateLock.unlock()
        waiters.forEach { $0.resume() }
    }

    private static func createTables(on db: Connection) throws {
        try db.execute("""
            CREATE TABLE IF NOT EXISTS search_meta (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS search_notes (
                id TEXT PRIMARY KEY,
                user_id TEXT NOT NULL,
                created_at REAL NOT NULL,
                text TEXT NOT NULL,
                cw TEXT NOT NULL,
                tags TEXT NOT NULL,
                is_just_renote INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_search_notes_created_at
                ON search_notes (created_at DESC);
            CREATE TABLE IF NOT EXISTS search_users (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                username TEXT NOT NULL,
                host TEXT NOT NULL,
                handle TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_search_users_username
                ON search_users (username);
            CREATE INDEX IF NOT EXISTS idx_search_users_handle
                ON search_users (handle);
            """)
    }

    private static func isBackfillCurrent(on db: Connection) -> Bool {
        let value = try? db.scalar(
            "SELECT value FROM search_meta WHERE key = 'backfill_version' LIMIT 1"
        ) as? String
        return value == currentBackfillVersion
    }

    private func attachHooks() {
        notesStorage.onWrite = { [weak self] note in
            self?.index(note: note)
        }
        notesStorage.onDelete = { [weak self] id in
            self?.deleteNote(id: id)
        }
        usersStorage.onWrite = { [weak self] user in
            self?.index(user: user)
        }
        usersStorage.onDelete = { [weak self] id in
            self?.deleteUser(id: id)
        }
    }

    // MARK: - Index Synchronization

    func index(note: Note) {
        stateLock.lock()
        if !backfillComplete {
            deletedNoteIDsDuringBackfill.remove(note.noteId)
        }
        stateLock.unlock()

        let text = note.text.lowercased()
        let cw = (note.contentWarning ?? "").lowercased()
        let tags = Self.encodeTags(note.tags)
        let isJustRenote: Int64 = note.justRenote ? 1 : 0
        let createdAt = note.date.timeIntervalSince1970

        do {
            try writerDB.run(
                """
                INSERT OR REPLACE INTO search_notes
                    (id, user_id, created_at, text, cw, tags, is_just_renote)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """,
                note.noteId,
                note.userId,
                createdAt,
                text,
                cw,
                tags,
                isJustRenote
            )
        } catch {
            print("[E] LocalSearchIndex index(note:) failed: \(error.localizedDescription)")
        }
    }

    func deleteNote(id: NoteID) {
        stateLock.lock()
        if !backfillComplete {
            deletedNoteIDsDuringBackfill.insert(id)
        }
        stateLock.unlock()

        do {
            try writerDB.run("DELETE FROM search_notes WHERE id = ?", id)
        } catch {
            print("[E] LocalSearchIndex deleteNote(id:) failed: \(error.localizedDescription)")
        }
    }

    func index(user: User) {
        stateLock.lock()
        if !backfillComplete {
            deletedUserIDsDuringBackfill.remove(user.userId)
        }
        stateLock.unlock()

        let name = user.name.lowercased()
        let username = user.username.lowercased()
        let host = user.host.lowercased()
        let handle = Self.encodeHandle(username: user.username, host: user.host)

        do {
            try writerDB.run(
                """
                INSERT OR REPLACE INTO search_users
                    (id, name, username, host, handle)
                VALUES (?, ?, ?, ?, ?)
                """,
                user.userId,
                name,
                username,
                host,
                handle
            )
        } catch {
            print("[E] LocalSearchIndex index(user:) failed: \(error.localizedDescription)")
        }
    }

    func deleteUser(id: UserID) {
        stateLock.lock()
        if !backfillComplete {
            deletedUserIDsDuringBackfill.insert(id)
        }
        stateLock.unlock()

        do {
            try writerDB.run("DELETE FROM search_users WHERE id = ?", id)
        } catch {
            print("[E] LocalSearchIndex deleteUser(id:) failed: \(error.localizedDescription)")
        }
    }

    private static func encodeTags(_ tags: [String]) -> String {
        tags.map { $0.lowercased() }.joined(separator: "\n")
    }

    private static func encodeHandle(username: String, host: String) -> String {
        "\(username)@\(host)".lowercased()
    }

    // MARK: - Background Backfill

    private func startBackfill() {
        let path = databasePath
        backfillTask = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            defer { self.markBackfillFinished() }

            guard let backfillReader = try? Connection(path, readonly: true) else { return }
            backfillReader.busyTimeout = 5

            self.backfillUsers(using: backfillReader)
            self.backfillNotes(using: backfillReader)

            do {
                try self.writerDB.run(
                    "INSERT OR REPLACE INTO search_meta (key, value) VALUES ('backfill_version', ?)",
                    Self.currentBackfillVersion
                )
            } catch {
                print("[E] LocalSearchIndex failed to record backfill_version: \(error.localizedDescription)")
            }
        }
    }

    private func backfillUsers(using reader: Connection) {
        let decoder = JSONDecoder()
        let batchSize = 200
        var offset = 0

        while true {
            var batch: [User] = []
            do {
                let rows = try reader.prepare(
                    "SELECT content FROM kv_user LIMIT ? OFFSET ?",
                    batchSize,
                    offset
                )
                var count = 0
                for row in rows {
                    count += 1
                    if let blob = row[0] as? Blob,
                       let user = try? decoder.decode(User.self, from: Data(blob.bytes))
                    {
                        batch.append(user)
                    }
                }
                if count == 0 { break }
                offset += count
            } catch {
                print("[E] LocalSearchIndex backfillUsers read failed: \(error.localizedDescription)")
                break
            }

            guard !batch.isEmpty else { continue }

            stateLock.lock()
            let deleted = deletedUserIDsDuringBackfill
            stateLock.unlock()

            do {
                try writerDB.transaction {
                    let stmt = try writerDB.prepare(
                        """
                        INSERT OR IGNORE INTO search_users
                            (id, name, username, host, handle)
                        VALUES (?, ?, ?, ?, ?)
                        """
                    )
                    for user in batch where !deleted.contains(user.userId) {
                        try stmt.run(
                            user.userId,
                            user.name.lowercased(),
                            user.username.lowercased(),
                            user.host.lowercased(),
                            Self.encodeHandle(username: user.username, host: user.host)
                        )
                    }
                }
            } catch {
                print("[E] LocalSearchIndex backfillUsers write failed: \(error.localizedDescription)")
            }
        }
    }

    private func backfillNotes(using reader: Connection) {
        let decoder = JSONDecoder()
        let batchSize = 200
        var offset = 0

        while true {
            var batch: [Note] = []
            do {
                let rows = try reader.prepare(
                    "SELECT content FROM kv_note LIMIT ? OFFSET ?",
                    batchSize,
                    offset
                )
                var count = 0
                for row in rows {
                    count += 1
                    if let blob = row[0] as? Blob,
                       let note = try? decoder.decode(Note.self, from: Data(blob.bytes))
                    {
                        batch.append(note)
                    }
                }
                if count == 0 { break }
                offset += count
            } catch {
                print("[E] LocalSearchIndex backfillNotes read failed: \(error.localizedDescription)")
                break
            }

            guard !batch.isEmpty else { continue }

            stateLock.lock()
            let deleted = deletedNoteIDsDuringBackfill
            stateLock.unlock()

            do {
                try writerDB.transaction {
                    let stmt = try writerDB.prepare(
                        """
                        INSERT OR IGNORE INTO search_notes
                            (id, user_id, created_at, text, cw, tags, is_just_renote)
                        VALUES (?, ?, ?, ?, ?, ?, ?)
                        """
                    )
                    for note in batch where !deleted.contains(note.noteId) {
                        let isJustRenote: Int64 = note.justRenote ? 1 : 0
                        try stmt.run(
                            note.noteId,
                            note.userId,
                            note.date.timeIntervalSince1970,
                            note.text.lowercased(),
                            (note.contentWarning ?? "").lowercased(),
                            Self.encodeTags(note.tags),
                            isJustRenote
                        )
                    }
                }
            } catch {
                print("[E] LocalSearchIndex backfillNotes write failed: \(error.localizedDescription)")
            }
        }
    }

    private func markBackfillFinished() {
        stateLock.lock()
        backfillComplete = true
        deletedNoteIDsDuringBackfill.removeAll()
        deletedUserIDsDuringBackfill.removeAll()
        let waiters = Array(backfillWaiters.values)
        backfillWaiters.removeAll()
        stateLock.unlock()
        waiters.forEach { $0.resume() }
    }

    func waitForBackfill() async {
        stateLock.lock()
        if backfillComplete {
            stateLock.unlock()
            return
        }
        stateLock.unlock()

        let waiterID = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                stateLock.lock()
                if backfillComplete || Task.isCancelled {
                    stateLock.unlock()
                    continuation.resume()
                    return
                }
                backfillWaiters[waiterID] = continuation
                stateLock.unlock()
            }
        } onCancel: { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            let waiter = self.backfillWaiters.removeValue(forKey: waiterID)
            self.stateLock.unlock()
            waiter?.resume()
        }
    }

    // MARK: - Search Queries

    func search(
        query: String,
        userLimit: Int,
        noteLimit: Int,
        accountId: String,
        mutedWords: [String]
    ) async throws -> LocalSearchResult {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return LocalSearchResult(users: [], notes: [])
        }
        try Task.checkCancellation()
        await waitForBackfill()
        try Task.checkCancellation()

        return try await withCheckedThrowingContinuation { continuation in
            searchQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: LocalSearchResult(users: [], notes: []))
                    return
                }
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                let users = userLimit > 0
                    ? self.queryUsersSync(
                        trimmedQuery: trimmed,
                        limit: userLimit,
                        accountId: accountId,
                        mutedWords: mutedWords
                    )
                    : []
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                let notes = noteLimit > 0
                    ? self.queryNotesSync(
                        trimmedQuery: trimmed,
                        limit: noteLimit,
                        accountId: accountId,
                        mutedWords: mutedWords
                    )
                    : []
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                continuation.resume(returning: LocalSearchResult(users: users, notes: notes))
            }
        }
    }

    private func queryUsersSync(
        trimmedQuery: String,
        limit: Int,
        accountId: String,
        mutedWords: [String]
    ) -> [SearchHit] {
        let rawNeedle = trimmedQuery.lowercased()
        let hasLeadingAt = rawNeedle.hasPrefix("@")
        let handleNeedle = hasLeadingAt ? String(rawNeedle.dropFirst()) : rawNeedle

        let pageSize = max(limit * 2, 40)
        let maxPages = 5
        let decoder = JSONDecoder()

        var hits: [SearchHit] = []
        var offset = 0

        for _ in 0 ..< maxPages {
            var candidateIDs: [String] = []
            do {
                let statement: Statement
                if hasLeadingAt && handleNeedle.isEmpty {
                    statement = try readDB.prepare(
                        """
                        SELECT id
                        FROM search_users
                        WHERE instr(name, ?) > 0
                        ORDER BY length(username) ASC, username ASC, id ASC
                        LIMIT ? OFFSET ?
                        """,
                        rawNeedle,
                        pageSize,
                        offset
                    )
                } else {
                    statement = try readDB.prepare(
                        """
                        SELECT id
                        FROM search_users
                        WHERE instr(username, ?) > 0
                           OR instr(handle, ?) > 0
                           OR instr(name, ?) > 0
                           OR instr(host, ?) > 0
                        ORDER BY
                          CASE
                            WHEN username = ? OR handle = ? THEN 0
                            WHEN substr(username, 1, length(?)) = ?
                              OR substr(handle, 1, length(?)) = ?
                              OR substr(name, 1, length(?)) = ? THEN 1
                            ELSE 2
                          END ASC,
                          length(username) ASC,
                          username ASC,
                          id ASC
                        LIMIT ? OFFSET ?
                        """,
                        handleNeedle,
                        handleNeedle,
                        rawNeedle,
                        rawNeedle,
                        handleNeedle,
                        handleNeedle,
                        handleNeedle,
                        handleNeedle,
                        handleNeedle,
                        handleNeedle,
                        rawNeedle,
                        rawNeedle,
                        pageSize,
                        offset
                    )
                }
                for row in statement {
                    if let id = row[0] as? String {
                        candidateIDs.append(id)
                    }
                }
            } catch {
                print("[E] LocalSearchIndex queryUsersSync failed: \(error.localizedDescription)")
                break
            }

            if candidateIDs.isEmpty { break }

            for id in candidateIDs {
                guard let user = hydrateUser(id: id, decoder: decoder) else { continue }
                if isUserMuted(user, accountId: accountId, mutedWords: mutedWords) { continue }
                hits.append(SearchHit(
                    id: user.userId,
                    name: user.name.isEmpty ? user.username : user.name,
                    subtitle: user.absoluteUsername,
                    hasContentWarning: false,
                    avatarURL: user.avatarUrl,
                    avatarBlurHash: user.avatarBlurHash
                ))
                if hits.count >= limit { return hits }
            }

            if candidateIDs.count < pageSize { break }
            offset += candidateIDs.count
        }

        return hits
    }

    private func queryNotesSync(
        trimmedQuery: String,
        limit: Int,
        accountId: String,
        mutedWords: [String]
    ) -> [SearchHit] {
        let needle = trimmedQuery.lowercased()
        let tagNeedle = needle.hasPrefix("#") ? String(needle.dropFirst()) : needle

        let pageSize = max(limit * 2, 40)
        let maxPages = 5
        let decoder = JSONDecoder()

        var hits: [SearchHit] = []
        var offset = 0

        for _ in 0 ..< maxPages {
            var candidateIDs: [String] = []
            do {
                let statement: Statement
                if tagNeedle.isEmpty {
                    statement = try readDB.prepare(
                        """
                        SELECT id
                        FROM search_notes
                        WHERE is_just_renote = 0
                          AND (instr(text, ?) > 0 OR instr(cw, ?) > 0)
                        ORDER BY created_at DESC, id DESC
                        LIMIT ? OFFSET ?
                        """,
                        needle,
                        needle,
                        pageSize,
                        offset
                    )
                } else {
                    statement = try readDB.prepare(
                        """
                        SELECT id
                        FROM search_notes
                        WHERE is_just_renote = 0
                          AND (instr(text, ?) > 0 OR instr(cw, ?) > 0 OR instr(tags, ?) > 0)
                        ORDER BY created_at DESC, id DESC
                        LIMIT ? OFFSET ?
                        """,
                        needle,
                        needle,
                        tagNeedle,
                        pageSize,
                        offset
                    )
                }
                for row in statement {
                    if let id = row[0] as? String {
                        candidateIDs.append(id)
                    }
                }
            } catch {
                print("[E] LocalSearchIndex queryNotesSync failed: \(error.localizedDescription)")
                break
            }

            if candidateIDs.isEmpty { break }

            for id in candidateIDs {
                guard let note = hydrateNote(id: id, decoder: decoder) else { continue }
                guard !note.justRenote else { continue }
                guard let author = hydrateUser(id: note.userId, decoder: decoder) else { continue }
                if isNoteMuted(note, author: author, accountId: accountId, mutedWords: mutedWords, decoder: decoder) {
                    continue
                }
                let hasCW = note.contentWarning != nil
                let subtitle = SearchHit.noteExcerpt(
                    warning: note.contentWarning,
                    text: note.text,
                    isHidden: false
                )
                hits.append(SearchHit(
                    id: note.noteId,
                    name: author.name.isEmpty ? author.username : author.name,
                    subtitle: subtitle,
                    hasContentWarning: hasCW,
                    avatarURL: author.avatarUrl,
                    avatarBlurHash: author.avatarBlurHash
                ))
                if hits.count >= limit { return hits }
            }

            if candidateIDs.count < pageSize { break }
            offset += candidateIDs.count
        }

        return hits
    }

    // MARK: - Hydration & Mute Filtering (Read-Only Connection)

    private func hydrateNote(id: NoteID, decoder: JSONDecoder) -> Note? {
        if let cached = notesStorage.cachedValue(forKey: id) {
            return cached
        }
        do {
            for row in try readDB.prepare("SELECT content FROM kv_note WHERE id = ? LIMIT 1", id) {
                if let blob = row[0] as? Blob {
                    return try decoder.decode(Note.self, from: Data(blob.bytes))
                }
            }
        } catch {
            print("[E] LocalSearchIndex hydrateNote(\(id)) failed: \(error.localizedDescription)")
        }
        return nil
    }

    private func hydrateUser(id: UserID, decoder: JSONDecoder) -> User? {
        if let cached = usersStorage.cachedValue(forKey: id) {
            return cached
        }
        do {
            for row in try readDB.prepare("SELECT content FROM kv_user WHERE id = ? LIMIT 1", id) {
                if let blob = row[0] as? Blob {
                    return try decoder.decode(User.self, from: Data(blob.bytes))
                }
            }
        } catch {
            print("[E] LocalSearchIndex hydrateUser(\(id)) failed: \(error.localizedDescription)")
        }
        return nil
    }

    private func isTextMuted(_ text: String, mutedWords: [String]) -> Bool {
        guard !mutedWords.isEmpty, !text.isEmpty else { return false }
        for word in mutedWords where !word.isEmpty {
            if text.contains(word) { return true }
        }
        return false
    }

    private func isUserMuted(_ user: User, accountId: String, mutedWords: [String]) -> Bool {
        if user.userId == accountId { return false }
        return isTextMuted(user.name, mutedWords: mutedWords)
            || isTextMuted(user.username, mutedWords: mutedWords)
            || isTextMuted(user.absoluteUsername, mutedWords: mutedWords)
    }

    private func isNoteMuted(
        _ note: Note,
        author: User,
        accountId: String,
        mutedWords: [String],
        decoder: JSONDecoder
    ) -> Bool {
        if note.userId == accountId { return false }
        if isTextMuted(note.text, mutedWords: mutedWords) { return true }
        if let cw = note.contentWarning, isTextMuted(cw, mutedWords: mutedWords) { return true }
        if note.tags.contains(where: { isTextMuted($0, mutedWords: mutedWords) }) { return true }
        if isTextMuted(author.name, mutedWords: mutedWords) { return true }
        if let renoteId = note.renoteId {
            guard let renote = hydrateNote(id: renoteId, decoder: decoder) else { return true }
            if renote.userId == accountId { return false }
            if isTextMuted(renote.text, mutedWords: mutedWords) { return true }
            if let rcw = renote.contentWarning, isTextMuted(rcw, mutedWords: mutedWords) { return true }
            guard let renoteAuthor = hydrateUser(id: renote.userId, decoder: decoder) else { return true }
            if isTextMuted(renoteAuthor.name, mutedWords: mutedWords) { return true }
        }
        return false
    }
}
