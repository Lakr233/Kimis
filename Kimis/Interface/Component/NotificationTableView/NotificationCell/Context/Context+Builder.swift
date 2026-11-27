//
//  Context+Builder.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/30.
//

import Foundation
import Module

extension NotificationCell.Context {
    convenience init(representing row: RemoteNotification.ListRow) {
        self.init(kind: .main, row: row)
    }
}
