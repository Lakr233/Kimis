import Foundation
import Module
import Network

@available(iOS 15, macOS 12, *)
public extension Source.NetworkWrapper {
    func searchNotes(query: String, limit: Int, untilId: NoteID?) async throws -> [SearchHit] {
        guard let ctx else { throw CancellationError() }
        let page = try await ctx.network.searchNotes(query: query, limit: limit, untilId: untilId)
        try Task.checkCancellation()
        ctx.spider.spidering(page.extracted)
        ctx.spider.spidering(page.result)
        return page.result.map { note in
            SearchHit(
                id: note.id, name: note.user.name ?? note.user.username,
                subtitle: SearchHit.noteExcerpt(warning: note.cw, text: note.text, isHidden: note.isHidden == true),
                hasContentWarning: note.cw != nil || note.isHidden == true,
                avatarURL: note.user.avatarUrl, avatarBlurHash: note.user.avatarBlurhash,
            )
        }
    }

    func searchUsers(query: String, limit: Int, offset: Int) async throws -> [SearchHit] {
        guard let ctx else { throw CancellationError() }
        let users = try await ctx.network.searchUsers(query: query, limit: limit, offset: offset)
        try Task.checkCancellation()
        ctx.spider.spidering(users)
        return users.map {
            SearchHit(
                id: $0.id, name: $0.name ?? $0.username,
                subtitle: "@\($0.username)@\($0.host ?? ctx.host.host ?? "")",
                avatarURL: $0.avatarUrl, avatarBlurHash: $0.avatarBlurhash,
            )
        }
    }

    func searchExactUser(username: String, host: String?) async throws -> [SearchHit] {
        guard let ctx else { throw CancellationError() }
        do {
            let page = try await ctx.network.searchExactUser(username: username, host: host)
            try Task.checkCancellation()
            guard let user = page.result else { throw SearchRequestError.invalidResponse }
            ctx.spider.spidering(page.extracted)
            ctx.spider.spidering(user)
            return [SearchHit(
                id: user.id, name: user.name ?? user.username,
                subtitle: "@\(user.username)@\(user.host ?? ctx.host.host ?? "")",
                avatarURL: user.avatarUrl, avatarBlurHash: user.avatarBlurhash,
            )]
        } catch SearchRequestError.notFound {
            return []
        }
    }
}

/// Search rows contain only the public warning when a note's body is hidden.
public struct SearchHit: Equatable, Sendable {
    public let id: String
    public let name: String
    public let subtitle: String?
    public let hasContentWarning: Bool
    public let avatarURL: String?
    public let avatarBlurHash: String?

    public init(id: String, name: String, subtitle: String?, hasContentWarning: Bool = false, avatarURL: String?, avatarBlurHash: String?) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.hasContentWarning = hasContentWarning
        self.avatarURL = avatarURL
        self.avatarBlurHash = avatarBlurHash
    }

    static func noteExcerpt(warning: String?, text: String?, isHidden: Bool) -> String? {
        guard !isHidden else { return nil }
        return (warning ?? text).map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    }
}
