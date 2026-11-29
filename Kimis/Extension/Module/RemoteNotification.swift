//
//  RemoteNotification.swift
//  Kimis
//
//  Created by Lakr Aream on 2023/1/15.
//

import Foundation
import Source

extension RemoteNotification.Kind {
    var actionEmoji: String {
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
        case .note: NSLocalizedString("New note", comment: "In-app notification subtitle for this Misskey event")
        case .follow: NSLocalizedString("Followed you", comment: "In-app notification subtitle when a user followed you")
        case .mention: NSLocalizedString("Mentioned you", comment: "In-app notification subtitle when a user mentioned you")
        case .reply: NSLocalizedString("Replied to you", comment: "In-app notification subtitle when a user replied to your note")
        case .renote: NSLocalizedString("Renoted your note", comment: "In-app notification subtitle when a user renoted your note")
        case .quote: NSLocalizedString("Quoted your note", comment: "In-app notification subtitle when a user quoted your note")
        case .reaction: NSLocalizedString("Reacted to your note", comment: "In-app notification subtitle when a user reacted to your note")
        case .pollVote: NSLocalizedString("Voted in your poll", comment: "In-app notification subtitle when a user voted in your poll")
        case .pollEnded: NSLocalizedString("Poll ended", comment: "Notification title when a poll has ended")
        case .receiveFollowRequest: NSLocalizedString("Sent you a follow request", comment: "In-app notification subtitle when a user sent a follow request")
        case .followRequestAccepted: NSLocalizedString("Accepted your follow request", comment: "In-app notification subtitle when a user accepted your follow request")
        case .groupInvited: NSLocalizedString("Invited you to a group", comment: "In-app notification subtitle when a user invited you to a group")
        case .app: NSLocalizedString("App Notification", comment: "Notification title for a third-party app notification")
        case .scheduledNotePosted: NSLocalizedString("Scheduled note has been posted", comment: "In-app notification subtitle for this Misskey event")
        case .scheduledNotePostFailed: NSLocalizedString("Failed to post scheduled note", comment: "In-app notification subtitle for this Misskey event")
        case .roleAssigned: NSLocalizedString("Role given", comment: "In-app notification subtitle for this Misskey event")
        case .chatRoomInvitationReceived: NSLocalizedString("You have been invited to a chat room", comment: "In-app notification subtitle for this Misskey event")
        case .achievementEarned: NSLocalizedString("Achievement unlocked", comment: "In-app notification subtitle for this Misskey event")
        case .exportCompleted: NSLocalizedString("Export completed", comment: "In-app notification subtitle for this Misskey event")
        case .login: NSLocalizedString("Someone logged in", comment: "In-app notification subtitle for this Misskey event")
        case .createToken: NSLocalizedString("An access token has been created", comment: "In-app notification subtitle for this Misskey event")
        case .test: NSLocalizedString("Test notification", comment: "In-app notification subtitle for this Misskey event")
        case .groupedReaction: NSLocalizedString("Reactions to your note", comment: "In-app notification subtitle for this Misskey event")
        case .groupedRenote: NSLocalizedString("Renotes of your note", comment: "In-app notification subtitle for this Misskey event")
        case .unknown: NSLocalizedString("Unknown Notification", comment: "In-app notification subtitle for this Misskey event")
        }
    }

    func pushTitle(userName: String) -> String {
        switch self {
        case .follow:
            String.localizedStringWithFormat(
                NSLocalizedString("%@ followed you", comment: "Push notification title; %@ is the user's display name"),
                userName,
            )
        case .mention:
            String.localizedStringWithFormat(
                NSLocalizedString("%@ mentioned you", comment: "Push notification title; %@ is the user's display name"),
                userName,
            )
        case .reply:
            String.localizedStringWithFormat(
                NSLocalizedString("%@ replied to you", comment: "Push notification title; %@ is the user's display name"),
                userName,
            )
        case .renote:
            String.localizedStringWithFormat(
                NSLocalizedString("%@ renoted your note", comment: "Push notification title; %@ is the user's display name"),
                userName,
            )
        case .quote:
            String.localizedStringWithFormat(
                NSLocalizedString("%@ quoted your note", comment: "Push notification title; %@ is the user's display name"),
                userName,
            )
        case .reaction:
            String.localizedStringWithFormat(
                NSLocalizedString("%@ reacted to your note", comment: "Push notification title; %@ is the user's display name"),
                userName,
            )
        case .pollVote:
            String.localizedStringWithFormat(
                NSLocalizedString("%@ voted in your poll", comment: "Push notification title; %@ is the user's display name"),
                userName,
            )
        case .receiveFollowRequest:
            String.localizedStringWithFormat(
                NSLocalizedString("%@ sent you a follow request", comment: "Push notification title; %@ is the user's display name"),
                userName,
            )
        case .followRequestAccepted:
            String.localizedStringWithFormat(
                NSLocalizedString("%@ accepted your follow request", comment: "Push notification title; %@ is the user's display name"),
                userName,
            )
        case .groupInvited:
            String.localizedStringWithFormat(
                NSLocalizedString("%@ invited you to a group", comment: "Push notification title; %@ is the user's display name"),
                userName,
            )
        default:
            String.localizedStringWithFormat(
                NSLocalizedString("%@ · %@", comment: "Notification title for an event without a dedicated actor format; first %@ is the display name, second %@ is the event title"),
                userName,
                title,
            )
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
