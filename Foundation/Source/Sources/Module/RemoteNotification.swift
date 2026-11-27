//
//  RemoteNotification.swift
//
//
//  Created by Lakr Aream on 2022/11/30.
//

import Foundation

public typealias RemoteNotificationID = RemoteNotification.ID

public class RemoteNotification: Codable, Identifiable, Hashable, Equatable {
    public var id: String {
        notificationId
    }

    public let notificationId: String
    public let createdAt: Date
    public let isRead: Bool
    public let type: Kind
    public let userId: String?
    public let noteId: String?
    public let reaction: String?
    /// Original note for a renote event. The tapped note remains the renote wrapper.
    public let renotedNoteId: String?

    /// Supplemental content is only for the signed-in notification list, not system banners.
    public let details: Details?

    public struct Details: Codable, Hashable {
        public let title: String?
        public let body: String?
        public let participantCount: Int?

        public init(title: String? = nil, body: String? = nil, participantCount: Int? = nil) {
            self.title = title
            self.body = body
            self.participantCount = participantCount
        }
    }

    public init(
        notificationId: String,
        createdAt: Date,
        isRead: Bool = false,
        type: Kind,
        userId: String? = nil,
        noteId: String? = nil,
        reaction: String? = nil,
        renotedNoteId: String? = nil,
        details: Details? = nil,
    ) {
        self.notificationId = notificationId
        self.createdAt = createdAt
        self.isRead = isRead
        self.type = type
        self.userId = userId
        self.noteId = noteId
        self.reaction = reaction
        self.renotedNoteId = renotedNoteId
        self.details = details
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(notificationId)
        hasher.combine(createdAt)
        hasher.combine(isRead)
        hasher.combine(type)
        hasher.combine(userId)
        hasher.combine(noteId)
        hasher.combine(reaction)
        hasher.combine(renotedNoteId)
        hasher.combine(details)
    }

    public static func == (lhs: RemoteNotification, rhs: RemoteNotification) -> Bool {
        lhs.notificationId == rhs.notificationId && lhs.createdAt == rhs.createdAt && lhs.isRead == rhs.isRead
            && lhs.type == rhs.type && lhs.userId == rhs.userId && lhs.noteId == rhs.noteId
            && lhs.reaction == rhs.reaction && lhs.renotedNoteId == rhs.renotedNoteId && lhs.details == rhs.details
    }

    public var actorId: String? {
        guard type.hasActor, let userId, !userId.isEmpty else { return nil }
        return userId
    }

    public var targetNoteId: String? {
        guard type.hasNote, let noteId, !noteId.isEmpty else { return nil }
        return noteId
    }
}

public extension RemoteNotification {
    enum Kind: String, Codable {
        case note
        case follow
        case mention
        case reply
        case renote
        case quote
        case reaction
        case pollVote
        case pollEnded
        case scheduledNotePosted
        case scheduledNotePostFailed
        case receiveFollowRequest
        case followRequestAccepted
        case groupInvited
        case roleAssigned
        case chatRoomInvitationReceived
        case exportCompleted
        case login
        case createToken
        case app
        case achievementEarned
        case test
        case groupedReaction = "reaction:grouped"
        case groupedRenote = "renote:grouped"

        case unknown

        public init(from decoder: Decoder) throws {
            let rawType = try decoder.singleValueContainer().decode(String.self)
            self = Self(rawValue: rawType) ?? .unknown
        }

        public var hasActor: Bool {
            switch self {
            case .note, .follow, .mention, .reply, .renote, .quote, .reaction, .pollVote, .pollEnded,
                 .receiveFollowRequest, .followRequestAccepted, .groupInvited, .chatRoomInvitationReceived:
                true
            default:
                false
            }
        }

        public var hasNote: Bool {
            switch self {
            case .note, .mention, .reply, .renote, .quote, .reaction, .pollVote, .pollEnded,
                 .scheduledNotePosted, .groupedReaction, .groupedRenote:
                true
            default:
                false
            }
        }
    }
}
