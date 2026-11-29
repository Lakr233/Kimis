//
//  TrendingList+Rows.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/27.
//

import ListViewKit
import UIKit

extension TrendingList {
    final class TopicRow: ListRowView {
        static let height: CGFloat = 60

        private let icon = UIImageView()
        private let title = UILabel()
        private let subtitle = UILabel()
        private var onSelect: (() -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)

            backgroundColor = .clear
            // Let the scroll view take over slow drags that start anywhere on the row.
            addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(selectTopic)))
            isAccessibilityElement = true
            accessibilityTraits = .button

            for view in [icon, title, subtitle] as [UIView] {
                view.isAccessibilityElement = false
                addSubview(view)
            }

            let padding = IH.preferredViewPadding()
            icon.contentMode = .scaleAspectFit
            icon.tintColor = .accent
            icon.image = UIImage(systemName: "number")
            icon.snp.makeConstraints { make in
                make.left.top.bottom.equalToSuperview().inset(padding)
                make.width.equalTo(20)
            }
            title.font = .systemFont(ofSize: 16, weight: .bold)
            title.textColor = .systemBlackAndWhite
            title.snp.makeConstraints { make in
                make.left.equalTo(icon.snp.right).offset(padding)
                make.bottom.equalTo(icon.snp.centerY).offset(4)
                make.right.equalToSuperview().offset(-padding)
            }
            subtitle.textColor = .systemBlackAndWhite.withAlphaComponent(0.5)
            subtitle.font = .systemFont(ofSize: 14, weight: .regular)
            subtitle.snp.makeConstraints { make in
                make.top.equalTo(title.snp.bottom).offset(2)
                make.left.equalTo(title.snp.left)
                make.right.equalToSuperview().offset(-padding)
            }
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func prepareForReuse() {
            super.prepareForReuse()
            title.text = nil
            subtitle.text = nil
            accessibilityLabel = nil
            accessibilityValue = nil
            onSelect = nil
        }

        func load(tag: String, usersCount: Int, onSelect: @escaping () -> Void) {
            let users = String.localizedStringWithFormat(NSLocalizedString("%lld users", comment: "Pluralized count of users"), Int64(usersCount))
            title.text = tag
            subtitle.text = users
            accessibilityLabel = tag
            accessibilityValue = users
            self.onSelect = onSelect
        }

        override func accessibilityActivate() -> Bool {
            guard let onSelect else { return false }
            onSelect()
            return true
        }

        @objc private func selectTopic() {
            onSelect?()
        }
    }

    final class FooterRow: ListRowView {
        // Preserve the old count footer followed by the 100-point progress footer.
        static let height = FooterCountView.footerHeight + 100

        private let label = UILabel()
        private let progress = ProgressFooterView()

        override init(frame: CGRect) {
            super.init(frame: frame)

            label.textAlignment = .center
            label.textColor = .systemBlackAndWhite.withAlphaComponent(0.25)
            label.font = .rounded(ofSize: 12, weight: .semibold)
            addSubview(label)
            label.snp.makeConstraints { make in
                make.top.equalToSuperview()
                make.left.right.equalToSuperview().inset(12)
                make.height.equalTo(FooterCountView.footerHeight)
            }

            addSubview(progress)
            progress.snp.makeConstraints { make in
                make.top.equalTo(label.snp.bottom)
                make.left.right.bottom.equalToSuperview()
            }
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func prepareForReuse() {
            super.prepareForReuse()
            label.text = nil
            progress.stopAnimate()
        }

        func load(count: Int, updating: Bool) {
            label.text = count > 0 ? String.localizedStringWithFormat(NSLocalizedString("%lld trending hashtags", comment: "Pluralized footer count of trending hashtags"), Int64(count)) : NSLocalizedString("No Trending Hashtags", comment: "Empty state footer when there are no trending hashtags")
            if updating {
                progress.animate()
            } else {
                progress.stopAnimate()
            }
        }
    }
}
