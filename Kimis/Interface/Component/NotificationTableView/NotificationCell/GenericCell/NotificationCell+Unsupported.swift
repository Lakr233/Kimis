//
//  NotificationCell+Unsupported.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/30.
//

import Combine
import UIKit

extension NotificationCell {
    class UnsupportedCell: NotificationCell {
        let title = UILabel()

        override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
            super.init(style: style, reuseIdentifier: reuseIdentifier)
            container.addSubview(title)
            title.textAlignment = .center
            title.font = .systemFont(ofSize: 12)
            title.textColor = .gray
        }

        override func layoutSubviews() {
            super.layoutSubviews()

            let bounds = container.bounds
            title.frame = bounds
        }

        override func prepareForReuse() {
            super.prepareForReuse()
            title.text = NSLocalizedString("Unsupported Notification", comment: "Placeholder row text for an unsupported notification type")
        }

        override func load(_ context: NotificationCell.Context) {
            super.load(context)
            title.text = String.localizedStringWithFormat(NSLocalizedString("Unsupported Notification (%@)", comment: "Row text for an unsupported notification type; %@ is the raw notification type"), context.notification?.type.rawValue ?? NSLocalizedString("Unknown", comment: "Fallback label when a value is unknown"))
        }
    }
}
