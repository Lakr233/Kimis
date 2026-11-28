//
//  NotificationTableView+Reload.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/30.
//

import Combine
import UIKit

extension NotificationTableView {
    func requestReload(
        toTarget target: [NotificationCell.Context], width: CGFloat, contentSizeCategory: UIContentSizeCategory, ticket: UUID,
    ) {
        assert(Thread.isMainThread)
        guard ticket == renderTicket, bounds.width == width,
              traitCollection.preferredContentSizeCategory == contentSizeCategory else { return }

        let anchor = renderedContentSizeCategory != contentSizeCategory ? readingAnchor { path in
            retainContext(atIndexPath: path)?.notification?.id
        } : nil
        renderedContentSizeCategory = contentSizeCategory
        notifications = target
        reloadData()
        if let anchor, let row = target.firstIndex(where: {
            $0.notification?.id == anchor.id || $0.row?.following.contains(where: { $0.id == anchor.id }) == true
        }) {
            restoreReadingAnchor(at: IndexPath(row: row, section: 0), offset: anchor.offset)
        }
    }
}
