import Network
import Source
import UIKit

// An intentionally small seam for deterministic local/online search and paging without a live server.
struct SearchResultsService {
    var local: (String, Int, Int) async throws -> LocalSearchResult
    var notes: (String, Int, String?) async throws -> [SearchHit]
    var notesByTag: (String, Int, String?) async throws -> [SearchHit]
    var users: (String, Int, Int) async throws -> [SearchHit]
    var exactUser: (String, String?) async throws -> [SearchHit]

    init(source: Source) {
        let requests = source.req!
        self.init(
            local: { query, userLimit, noteLimit in
                try await source.searchLocal(query: query, userLimit: userLimit, noteLimit: noteLimit)
            },
            notes: requests.searchNotes,
            notesByTag: requests.searchNotesByTag,
            users: requests.searchUsers,
            exactUser: requests.searchExactUser
        )
    }

    init(
        local: @escaping (String, Int, Int) async throws -> LocalSearchResult,
        notes: @escaping (String, Int, String?) async throws -> [SearchHit],
        notesByTag: @escaping (String, Int, String?) async throws -> [SearchHit],
        users: @escaping (String, Int, Int) async throws -> [SearchHit],
        exactUser: @escaping (String, String?) async throws -> [SearchHit]
    ) {
        self.local = local
        self.notes = notes
        self.notesByTag = notesByTag
        self.users = users
        self.exactUser = exactUser
    }
}

struct SearchResults {
    enum Kind: CaseIterable, Hashable {
        case users, notes

        var title: String {
            switch self {
            case .users: NSLocalizedString("Users", comment: "Navigation title for popular users list")
            case .notes: NSLocalizedString("Notes", comment: "User profile segment tab for notes")
            }
        }

        var rowType: String {
            switch self {
            case .users: NSLocalizedString("User", comment: "Search result kind for a user")
            case .notes: NSLocalizedString("Note", comment: "")
            }
        }

        var route: ControllerRouting.RoutingTag { self == .users ? .user : .note }
    }

    struct Handle: Equatable {
        let username: String
        let host: String?

        init?(_ query: String) {
            guard query.hasPrefix("@"), !query.contains(where: \.isWhitespace) else { return nil }
            let parts = query.dropFirst().split(separator: "@", omittingEmptySubsequences: false)
            guard (1 ... 2).contains(parts.count), parts.allSatisfy({ !$0.isEmpty }) else { return nil }
            username = String(parts[0])
            host = parts.count == 2 ? String(parts[1]) : nil
        }

        func isRemote(from localHost: String?) -> Bool {
            guard let host else { return false }
            return host.caseInsensitiveCompare(localHost ?? "") != .orderedSame
        }
    }

    struct Hashtag: Equatable {
        let tag: String

        init?(_ query: String) {
            guard query.hasPrefix("#"), !query.contains(where: \.isWhitespace) else { return nil }
            let stripped = String(query.dropFirst())
            guard !stripped.isEmpty, !stripped.contains("#") else { return nil }
            tag = stripped
        }
    }

    struct Group {
        enum LocalStatus: Equatable { case pending, ready }
        enum OnlineStatus: Equatable { case idle, loading, ready, failed, unsupported }

        var hits: [SearchHit] = []
        var localStatus: LocalStatus = .pending
        var onlineStatus: OnlineStatus = .idle
        var onlineSeenIDs: Set<String> = []
        var noteCursor: String?
        var userOffset = 0
        var hasMore = false

        mutating func applyLocal(_ localHits: [SearchHit]) {
            if hits.isEmpty {
                hits = localHits
            } else {
                // If online results already arrived, keep their fresher metadata and append local-only hits.
                let merged = SearchHit.merge(existing: hits, incoming: localHits, preferIncomingMetadata: false)
                hits = merged.hits
            }
            localStatus = .ready
        }

        mutating func mergeOnline(_ page: [SearchHit], kind: Kind, limit: Int, exact: Bool) {
            let merged = SearchHit.merge(existing: hits, incoming: page, preferIncomingMetadata: true)
            hits = merged.hits

            let newOnlineCount = page.reduce(into: 0) { count, hit in
                if onlineSeenIDs.insert(hit.id).inserted { count += 1 }
            }

            // Misskey applies the same offset/limit separately to names and profile descriptions,
            // so its combined response may be larger than the requested window.
            if kind == .users, !exact { userOffset += limit }
            let nextNoteCursor = page.last?.id
            hasMore = !exact && page.count >= limit && newOnlineCount > 0
                && (kind == .users || (nextNoteCursor != nil && nextNoteCursor != noteCursor))
            if let nextNoteCursor { noteCursor = nextNoteCursor }
            onlineStatus = .ready
        }
    }

    let query: String
    var users = Group()
    var notes = Group()
    var scope: Kind?
    var position: CGFloat = 0

    var handle: Handle? { Handle(query) }
    var hashtag: Hashtag? { Hashtag(query) }
    var kinds: [Kind] {
        if handle != nil { return [.users] }
        if hashtag != nil { return [.notes] }
        return Kind.allCases
    }

    subscript(_ kind: Kind) -> Group {
        get { kind == .users ? users : notes }
        set {
            switch kind {
            case .users: users = newValue
            case .notes: notes = newValue
            }
        }
    }
}
