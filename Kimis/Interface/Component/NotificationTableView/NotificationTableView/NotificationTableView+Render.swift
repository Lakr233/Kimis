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
            self.requestReload(toTarget: build, ticket: ticket)
        }
    }

    static func translate(
        notifications target: [RemoteNotification],
        readAllBefore: Date,
        cachedRenoteTarget: (String) -> String? = { _ in nil },
    ) -> [NotificationCell.Context] {
        var build: [NotificationCell.Context] = [.init(kind: .separator)]
        for row in RemoteNotification.listRows(from: target, cachedRenoteTarget: cachedRenoteTarget) {
            let context = NotificationCell.Context(representing: row)
            context.read = row.isRead(beforeOrAt: readAllBefore)
            build.append(context)
            build.append(.init(kind: .separator))
        }
        return build
    }
}
