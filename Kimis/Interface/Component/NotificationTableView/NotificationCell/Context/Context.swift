//
//  Context.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/30.
//

import UIKit

extension NotificationCell {
    class Context: Identifiable, Equatable, Hashable {
        var id: Int { hashValue }

        let kind: CellKind
        var cellHeight: CGFloat = 0 // TODO: 0
        let row: RemoteNotification.ListRow?
        var notification: RemoteNotification? { row?.leading }
        var snapshot: (any AnySnapshot)?
        var read: Bool = false

        init(kind: CellKind, row: RemoteNotification.ListRow? = nil) {
            self.kind = kind
            self.row = row

            if let height = kind.designatedHeight {
                cellHeight = height
            }
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(notification)
            hasher.combine(row?.following)
        }

        static func == (lhs: NotificationCell.Context, rhs: NotificationCell.Context) -> Bool {
            lhs.hashValue == rhs.hashValue
        }
    }
}
