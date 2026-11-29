import Network
import Source
import UIKit

// An intentionally small seam for deterministic previews/paging without a live server.
struct SearchResultsService {
    var notes: (String, Int, String?) async throws -> [SearchHit]
    var users: (String, Int, Int) async throws -> [SearchHit]
    var exactUser: (String, String?) async throws -> [SearchHit]

    init(source: Source) {
        let requests = source.req!
        self.init(notes: requests.searchNotes, users: requests.searchUsers, exactUser: requests.searchExactUser)
    }

    init(
        notes: @escaping (String, Int, String?) async throws -> [SearchHit],
        users: @escaping (String, Int, Int) async throws -> [SearchHit],
        exactUser: @escaping (String, String?) async throws -> [SearchHit],
    ) {
        self.notes = notes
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

        var previewLimit: Int { self == .users ? 2 : 3 }
        var route: ControllerRouting.RoutingTag { self == .users ? .user : .note }
    }

    struct Handle {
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

    struct Group {
        enum Status: Equatable { case pending, ready, failed, unsupported }
        var hits: [SearchHit] = []
        var status: Status = .pending
        var noteCursor: String?
        var userOffset = 0
        var hasMore = false

        mutating func append(_ page: [SearchHit], kind: Kind, limit: Int, exact: Bool) {
            var seen = Set(hits.map(\.id))
            let added = page.filter { seen.insert($0.id).inserted }
            hits.append(contentsOf: added)
            // Misskey applies the same offset/limit separately to names and profile descriptions,
            // so its combined response may be larger than the requested window.
            if kind == .users, !exact { userOffset += limit }
            let nextNoteCursor = page.last?.id
            hasMore = !exact && page.count >= limit && !added.isEmpty
                && (kind == .users || nextNoteCursor != noteCursor)
            if let nextNoteCursor { noteCursor = nextNoteCursor }
            status = .ready
        }
    }

    let query: String
    var users = Group()
    var notes = Group()
    var scope: Kind?
    var position: CGFloat = 0

    var handle: Handle? { Handle(query) }
    var kinds: [Kind] { handle == nil ? Kind.allCases : [.users] }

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
