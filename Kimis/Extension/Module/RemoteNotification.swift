//
//  RemoteNotification.swift
//  Kimis
//
//  Created by Lakr Aream on 2023/1/15.
//

import UIKit

extension RemoteNotification.Kind {
    var tintIcon: UIImage? {
        switch self {
        case .follow: UIImage(systemName: "person.crop.circle.badge.plus")
        case .mention: UIImage(systemName: "at")
        case .reply: UIImage(systemName: "arrowshape.turn.up.left.circle.fill")
        case .renote: UIImage(systemName: "arrowshape.turn.up.right.circle.fill")
        case .quote: UIImage(systemName: "quote.bubble")
        case .reaction: nil
        case .pollVote: UIImage(systemName: "checkmark.circle.fill")
        case .pollEnded: UIImage(systemName: "timeline.selection")
        case .receiveFollowRequest: UIImage(systemName: "person.crop.square")
        case .followRequestAccepted: UIImage(systemName: "person.crop.circle.badge.checkmark")
        case .groupInvited: UIImage(systemName: "person.fill.badge.plus")
        case .app: UIImage(systemName: "app.badge.fill")
        default: UIImage(systemName: "questionmark.circle")
        }
    }

    var title: String {
        switch self {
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
        default: NSLocalizedString("Unknown Notification", comment: "Fallback title for an unrecognized notification type")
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
        case .pollEnded:
            NSLocalizedString("Poll ended", comment: "Notification title when a poll has ended")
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
        case .app:
            NSLocalizedString("App Notification", comment: "Notification title for a third-party app notification")
        default:
            NSLocalizedString("Unknown Notification", comment: "Fallback title for an unrecognized notification type")
        }
    }
}
