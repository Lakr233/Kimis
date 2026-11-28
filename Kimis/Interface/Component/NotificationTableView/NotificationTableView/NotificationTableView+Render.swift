//
//  NotificationTableView+Render.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/30.
//

import UIKit

extension NotificationTableView {
    func requestRenderUpdate(
        target: [RemoteNotification],
        readAllBefore: Date = Date(timeIntervalSince1970: 0),
        width: CGFloat,
        contentSizeCategory: UIContentSizeCategory,
        ticket: UUID,
    ) {
        let build = Self.translate(notifications: target, readAllBefore: readAllBefore) { [weak source] wrapperId in
            source?.notes.retain(wrapperId)?.renoteId
        }
        build.forEach { $0.renderLayout(usingWidth: width, source: source, contentSizeCategory: contentSizeCategory) }
        withMainActor {
            self.requestReload(toTarget: build, width: width, contentSizeCategory: contentSizeCategory, ticket: ticket)
        }
    }

    static func translate(
        notifications target: [RemoteNotification],
        readAllBefore: Date,
        cachedRenoteTarget: (String) -> String? = { _ in nil },
    ) -> [NotificationCell.Context] {
        var build: [NotificationCell.Context] = []
        for row in RemoteNotification.listRows(from: target, cachedRenoteTarget: cachedRenoteTarget) {
            if !build.isEmpty {
                build.append(.init(kind: .separator))
            }
            let context = NotificationCell.Context(representing: row)
            context.read = row.isRead(beforeOrAt: readAllBefore)
            build.append(context)
        }
        return build
    }
}
