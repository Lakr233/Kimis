//
//  Module+Notification.swift
//
//
//  Created by Lakr Aream on 2022/11/30.
//

import BetterCodable
import Foundation

public struct NMNotification: Codable {
    public let id: String
    public let createdAt: String
    @LossyOptional public var isRead: Bool?
    public let type: NotificationType

    public enum NotificationType: String, Codable {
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
        case test
        case groupedReaction = "reaction:grouped"
        case groupedRenote = "renote:grouped"
        case achievementEarned

        case unknown

        public init(from decoder: Decoder) throws {
            self = try NotificationType(
                rawValue: decoder.singleValueContainer().decode(RawValue.self),
            ) ?? .unknown
        }
    }

    // Optional variant fields should not prevent an otherwise valid row from rendering.
    @LossyOptional public var user: NMUserLite?
    @LossyOptional public var userId: String?
    @LossyOptional public var note: NMNote?
    @LossyOptional public var reaction: String?
    @LossyOptional public var choice: Int?
    @LossyOptional public var body: String?
    @LossyOptional public var header: String?
    @LossyOptional public var icon: String?
    @LossyOptional public var message: String?
    @LossyOptional public var role: Role?
    @LossyOptional public var invitation: Invitation?
    @LossyOptional public var achievement: String?
    @LossyOptional public var exportedEntity: String?
    @LossyOptional public var reactions: [GroupedReaction]?
    @LossyOptional public var users: [GroupedUser]?

    public struct Role: Codable {
        public let name: String
    }

    public struct Invitation: Codable {
        public let room: Room

        public struct Room: Codable {
            public let name: String
        }
    }

    // Only the participant count is needed; don't copy grouped profiles or emoji into the cache.
    public struct GroupedUser: Codable {
        public let id: String
    }

    public struct GroupedReaction: Codable {
        public let user: GroupedUser
    }
}
