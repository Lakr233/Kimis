import Foundation
import ModuleBridge
import Network

extension Source {
    /// Only the account that made the request may persist its create response.
    func persistCreatedNote(_ result: Network.NoteFetchResult<NMNote?>) -> Note? {
        guard let wire = result.result, !wire.id.isEmpty,
              wire.userId == receipt.accountId, wire.user.id == receipt.accountId,
              wire.user.host == nil, let note = Note.converting(wire) else { return nil }
        spider.spidering(result.extracted)
        spider.spidering(wire)
        return note
    }
}

extension TimelineSource {
    func canInsertConfirmedPost(_ note: NMNote, owner: String, requestedReplyOrRenote: Bool) -> Bool {
        guard !requestedReplyOrRenote, !note.id.isEmpty,
              note.userId == owner, note.user.id == owner, note.user.host == nil,
              note.isHidden != true, note.channelId == nil, note.replyId == nil, note.renoteId == nil,
              note.visibleUserIds?.isEmpty != false else { return false }
        switch (endpoint, note.visibility) {
        case (.home, "public"), (.home, "home"), (.home, "followers"):
            return true
        case (.hybrid, "public"), (.hybrid, "home"), (.hybrid, "followers"),
             (.local, "public"), (.global, "public"):
            // Instance metadata alone does not prove this account's role can read the feed.
            return hasSuccessfulFeedRead
        default:
            return false
        }
    }

    /// The create receipt proves this note exists, not that any interval of the feed was scanned.
    /// Keep it out of coverage, the contiguous cache, and all REST cursors until fetched.
    @discardableResult
    func insertConfirmedPost(_ note: NMNote, requestedReplyOrRenote: Bool = false) -> Bool {
        guard let ctx, ctx.availableTimelineEndpoints.contains(endpoint) else { return false }
        var handled = false
        beginTransaction { order in
            guard self.canInsertConfirmedPost(note, owner: ctx.receipt.accountId, requestedReplyOrRenote: requestedReplyOrRenote) else { return }
            if self.coverage.segments.contains(where: { $0.contains(note.id) }) ||
                self.dataSource.nodes.contains(where: { $0.representedNotes().contains(note.id) }) {
                handled = true
                return
            }
            // A delayed acknowledgement of an older post isn't the new head.
            guard self.coverage.segments.first?.first.map({ note.id > $0 }) ?? true,
                  !self.confirmedPosts.keys.contains(where: { $0 > note.id }),
                  ctx.notes.retain(note.id) != nil, !ctx.isNoteMuted(noteId: note.id) else { return }
            let node = NoteNode(main: note.id, incompleteHeader: nil, replies: [])
            self.confirmedPosts[note.id] = node
            self.patches.append(.init(kind: .insert, order: order, rows: [.note(node)], revealsHead: true))
            handled = true
        }
        return handled
    }

    /// Commit under the same barrier as the coverage update, not from a fetch's
    /// initial snapshot: a create can finish during any REST request.
    func appendFetchedPatch(kind: PatchKind, order: Int, rows: [Row], rawIDs: [NoteID]) -> Bool {
        var retired: Set<UUID> = []
        let reconciled: [Row] = rows.map { row in
            guard case let .note(node) = row else { return row }
            var existing: NoteNode?
            for id in node.representedNotes() {
                guard let post = confirmedPosts.removeValue(forKey: id) else { continue }
                retired.insert(post.presentationID)
                if id == node.main, node.replies.isEmpty, node.incompleteHeader == nil { existing = post }
            }
            return existing.map(Row.note) ?? row
        }
        // A server row may have been filtered after storage; retire its create-only row too.
        for id in rawIDs {
            if let post = confirmedPosts.removeValue(forKey: id) { retired.insert(post.presentationID) }
        }
        guard !reconciled.isEmpty || !retired.isEmpty || kind.isSplice else { return false }
        patches.append(.init(kind: kind, order: order, rows: reconciled, replacingPosts: retired))
        return true
    }
}
