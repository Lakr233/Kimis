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
        case .reaction, .groupedReaction: UIImage(systemName: "heart")
        case .groupedRenote: UIImage(systemName: "arrow.2.squarepath")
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
        case .scheduledNotePosted: "Scheduled note published"
        case .scheduledNotePostFailed: "Scheduled note failed to publish"
        case .roleAssigned: "Role assigned"
        case .chatRoomInvitationReceived: "Chat room invitation"
        case .achievementEarned: "Achievement earned"
        case .exportCompleted: "Export completed"
        case .login: "New sign-in"
        case .createToken: "Access token created"
        case .test: "Test notification"
        case .groupedReaction: "New reactions"
        case .groupedRenote: "New renotes"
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

    var supplementaryLines: [String] {
        guard let details else { return [] }
        var lines = [details.title, details.body].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if let count = details.participantCount, count > 0 {
            lines.append(count == 1 ? "1 person" : "\(count) people")
        }
        return lines
    }
}
