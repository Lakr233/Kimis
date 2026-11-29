//
//  TrendingList+Rows.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/27.
//

import UIKit

extension TrendingList {
    final class TopicCell: DiscoverCollectionCell {
        private let title = UILabel()
        private let subtitle = UILabel()

        override init(frame: CGRect) {
            super.init(frame: frame)

            let icon = UIImageView(image: UIImage(systemName: "number"))
            icon.contentMode = .scaleAspectFit
            icon.tintColor = .accent
            icon.snp.makeConstraints { $0.width.height.equalTo(20) }

            title.font = .preferredFont(forTextStyle: .headline)
            title.textColor = .label
            title.adjustsFontForContentSizeCategory = true
            title.numberOfLines = 1
            title.lineBreakMode = .byTruncatingTail
            subtitle.font = .preferredFont(forTextStyle: .subheadline)
            subtitle.textColor = .secondaryLabel
            subtitle.adjustsFontForContentSizeCategory = true
            subtitle.numberOfLines = 0
            for view in [icon, title, subtitle] as [UIView] { view.isAccessibilityElement = false }

            let labels = UIStackView(arrangedSubviews: [title, subtitle])
            labels.axis = .vertical
            labels.spacing = 2
            let row = UIStackView(arrangedSubviews: [icon, labels])
            row.alignment = .center
            row.spacing = 12
            contentView.addSubview(row)
            row.snp.makeConstraints { make in
                make.leading.trailing.equalToSuperview().inset(12)
                make.top.bottom.equalToSuperview().inset(8)
                make.height.greaterThanOrEqualTo(44)
            }
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        func configure(tag: String, usersCount: Int) {
            let users = String.localizedStringWithFormat(NSLocalizedString("%lld users", comment: "Pluralized count of users"), Int64(usersCount))
            title.text = tag
            subtitle.text = users
            accessibilityLabel = tag
            accessibilityValue = users
        }
    }
}
