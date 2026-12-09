//
//  NotificationCell+Separator.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/30.
//

import Combine
import UIKit

extension NotificationCell {
    class SeparatorCell: NotificationCell {
        override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
            super.init(style: style, reuseIdentifier: reuseIdentifier)
            #if targetEnvironment(macCatalyst)
                container.backgroundColor = .separator.withAlphaComponent(0.5)
            #else
                container.backgroundColor = .separator
            #endif
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            #if !targetEnvironment(macCatalyst)
                container.frame = contentView.bounds
            #endif
        }
    }
}
