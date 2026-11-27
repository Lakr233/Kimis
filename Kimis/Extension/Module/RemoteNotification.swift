//
//  RemoteNotification.swift
//  Kimis
//
//  Created by Lakr Aream on 2023/1/15.
//

import Source
import UIKit

extension RemoteNotification.Kind {
    var tintIcon: UIImage? {
        switch self {
        case .note: UIImage(systemName: "bell.badge")
        case .follow: UIImage(systemName: "person.crop.circle.badge.plus")
        case .mention: UIImage(systemName: "at")
        case .reply: UIImage(systemName: "arrowshape.turn.up.left.circle.fill")
        case .renote: UIImage(systemName: "arrowshape.turn.up.right.circle.fill")
        case .quote: UIImage(systemName: "quote.bubble")
        case .reaction: nil
        case .groupedReaction: UIImage(systemName: "heart")
        case .groupedRenote: Self.renote.tintIcon
        case .pollVote: UIImage(systemName: "checkmark.circle.fill")
        case .pollEnded: UIImage(systemName: "timeline.selection")
        case .receiveFollowRequest: UIImage(systemName: "person.crop.square")
        case .followRequestAccepted: UIImage(systemName: "person.crop.circle.badge.checkmark")
        case .groupInvited: UIImage(systemName: "person.fill.badge.plus")
        case .app: UIImage(systemName: "app.badge.fill")
        case .scheduledNotePosted: UIImage(systemName: "paperplane")
        case .scheduledNotePostFailed: UIImage(systemName: "exclamationmark.triangle")
        case .roleAssigned: UIImage(systemName: "checkmark.shield")
        case .chatRoomInvitationReceived: UIImage(systemName: "bubble.left.and.bubble.right")
        case .achievementEarned: UIImage(systemName: "rosette")
        case .exportCompleted: UIImage(systemName: "archivebox")
        case .login: UIImage(systemName: "lock.shield")
        case .createToken: UIImage(systemName: "key")
        case .test: UIImage(systemName: "bell.badge")
        case .unknown: UIImage(systemName: "bell")
        }
    }

    var compactEmoji: String {
        switch self {
        case .note: "📝"
        case .follow, .receiveFollowRequest: "👤"
        case .mention: "📣"
        case .reply: "↩️"
        case .renote, .groupedRenote: "🔁"
        case .quote: "💬"
        case .reaction, .groupedReaction: "❤️"
        case .pollVote, .pollEnded: "📊"
        case .followRequestAccepted: "✅"
        case .groupInvited, .chatRoomInvitationReceived: "✉️"
        case .app: "📱"
        case .scheduledNotePosted: "📤"
        case .scheduledNotePostFailed: "⚠️"
        case .roleAssigned: "🛡️"
        case .achievementEarned: "🏆"
        case .exportCompleted: "📦"
        case .login: "🔐"
        case .createToken: "🔑"
        case .test, .unknown: "🔔"
        }
    }

    var title: String {
        switch self {
        case .note: "New note"
        case .follow: "Followed you"
        case .mention: "Mentioned you"
        case .reply: "Replied to you"
        case .renote: "Forward your note"
        case .quote: "Quote"
        case .reaction: "Reacted with you"
        case .pollVote: "Voted a poll"
        case .pollEnded: "Poll ended"
        case .receiveFollowRequest: "You have a follow request"
        case .followRequestAccepted: "Your follow request was accepted"
        case .groupInvited: "You are invited"
        case .app: "Application Message"
        case .scheduledNotePosted: "Scheduled note has been posted"
        case .scheduledNotePostFailed: "Failed to post scheduled note"
        case .roleAssigned: "Role given"
        case .chatRoomInvitationReceived: "You have been invited to a chat room"
        case .achievementEarned: "Achievement unlocked"
        case .exportCompleted: "Export completed"
        case .login: "Someone logged in"
        case .createToken: "An access token has been created"
        case .test: "Test notification"
        case .groupedReaction: "Reactions to your note"
        case .groupedRenote: "Renotes of your note"
        case .unknown: "Notification"
        }
    }
}

extension RemoteNotification {
    func actor(in source: Source?) -> User? {
        if let actor = source?.users.retain(actorId) { return actor }
        // In these variants only, the author is also a meaningful identity for the event.
        guard type == .note || type == .pollEnded else { return nil }
        return source?.users.retain(source?.notes.retain(targetNoteId)?.userId)
    }

    func notePreview(in source: Source?, parser: TextParser, forBanner: Bool = false) -> NSMutableAttributedString {
        guard let source, let note = source.notes.retain(targetNoteId) else { return .init() }

        func preview(_ note: Note) -> NSMutableAttributedString {
            if forBanner, note.visibility != "public" || note.contentWarning != nil || note.attachments.contains(where: \.isSensitive) {
                return .init()
            }
            if let warning = note.contentWarning {
                // The note itself is revealed only in its normal detail screen.
                let text = NSMutableAttributedString(string: warning.isEmpty ? "Content warning" : warning)
                parser.attributeFullFill(text)
                return text
            }
            if note.attachments.contains(where: \.isSensitive) {
                return .init(string: "Sensitive content")
            }
            let body = parser.compileNoteBody(withNote: note, removeDuplicatedNewLines: true)
            if !note.attachments.isEmpty {
                let prefix = body.length > 0 ? " " : ""
                body.append(NSAttributedString(string: "\(prefix)📎x\(note.attachments.count)"))
            }
            return body
        }

        let body = preview(note)
        if note.contentWarning == nil, note.text.isEmpty, !note.attachments.contains(where: \.isSensitive),
           (!forBanner || note.visibility == "public"), let renote = source.notes.retain(note.renoteId)
        {
            return parser.connect(strings: [body, preview(renote)], separator: " ")
        }
        return body
    }
}

extension RemoteNotification.ListRow {
    var messageLines: [String] {
        let kind = leading.type
        let title = kind.title
        let detail = leading.details?.body?.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = detail.flatMap { $0.isEmpty ? nil : $0 }

        if count > 1 {
            // Keep the newest actor and action glyph in the same places as a single notice.
            return [kind == .reaction ? "\(count) reactions to your note" : "\(count) renotes of your note"]
        }

        switch kind {
        case .app:
            let header = leading.details?.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            return [header.flatMap { $0.isEmpty ? nil : $0 } ?? title, body].compactMap { $0 }
        case .exportCompleted:
            // The wire value is an enum, not a user-facing label or a download URL.
            let entities = [
                "antenna": "antennas", "blocking": "blocked users", "clip": "clips", "customEmoji": "custom emojis",
                "favorite": "favorites", "following": "following", "muting": "muted users", "note": "notes", "userList": "lists",
            ]
            return [body.flatMap { entities[$0] }.map { "Export of \($0) has been completed" } ?? title]
        case .groupedReaction, .groupedRenote:
            guard let count = leading.details?.participantCount, count > 0 else { return [title] }
            if kind == .groupedReaction { return [count == 1 ? "1 user reacted" : "\(count) users reacted"] }
            return [count == 1 ? "Renote from 1 user" : "Renote from \(count) users"]
        case .test:
            return [title, "Notifications look like this"]
        case .createToken:
            return [title, "If you did not create this, delete it in Manage access tokens."]
        case .roleAssigned, .chatRoomInvitationReceived, .followRequestAccepted:
            return [title, body].compactMap { $0 }
        default:
            // Never show raw achievement identifiers or unsupported metadata as user-facing labels.
            return [title]
        }
    }
}
