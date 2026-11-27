//
//  RemoteNotification.swift
//
//
//  Created by Lakr Aream on 2022/11/30.
//

import Foundation
import Module
import NetworkModule
import SwiftDate

public extension RemoteNotification {
    static func converting(_ notification: NMNotification) -> RemoteNotification? {
        guard let date = notification.createdAt.toISODate(nil, region: nil)?.date else {
            return nil
        }
        let type = Kind(rawValue: notification.type.rawValue) ?? .unknown
        let details: Details? = switch notification.type {
        case .app: .init(title: notification.header, body: notification.body)
        case .followRequestAccepted: notification.message.map { .init(body: $0) }
        case .roleAssigned: notification.role.map { .init(body: $0.name) }
        case .chatRoomInvitationReceived: notification.invitation.map { .init(body: $0.room.name) }
        case .achievementEarned: notification.achievement.map { .init(body: $0) }
        case .exportCompleted: notification.exportedEntity.map { .init(body: $0) }
        case .groupedReaction:
            notification.reactions.map { .init(participantCount: Set($0.map(\.user.id)).count) }
        case .groupedRenote:
            notification.users.map { .init(participantCount: Set($0.map(\.id)).count) }
        default: nil
        }
        return RemoteNotification(
            notificationId: notification.id,
            createdAt: date,
            isRead: notification.isRead ?? false,
            type: type,
            userId: type.hasActor ? notification.userId ?? notification.user?.id : nil,
            noteId: type.hasNote ? notification.note?.id : nil,
            reaction: type == .reaction ? notification.reaction : nil,
            renotedNoteId: type == .renote ? notification.note?.renoteId : nil,
            details: details,
        )
    }
}
