//
//  FooterCountView.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/29.
//

import UIKit

class FooterCountView: UITableViewHeaderFooterView {
    let label = UILabel()

    static let identifier = "footer"
    static let footerHeight: CGFloat = 128

    override init(reuseIdentifier: String?) {
        super.init(reuseIdentifier: reuseIdentifier)

        label.textAlignment = .center
        label.textColor = .systemBlackAndWhite.withAlphaComponent(0.25)
        label.font = .rounded(ofSize: 12, weight: .semibold)
        addSubview(label)

        label.snp.makeConstraints { make in
            make.edges.equalToSuperview().inset(
                UIEdgeInsets(horizontal: 12, vertical: 0),
            )
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        label.text = ""
    }

    func set(title: String) {
        label.text = title
    }
}

final class NoteTimestampFooterView: UITableViewHeaderFooterView {
    static let identifier = "noteTimestampFooter"
    static let minimumHeight = FooterCountView.footerHeight

    private let label = UILabel()

    override init(reuseIdentifier: String?) {
        super.init(reuseIdentifier: reuseIdentifier)

        label.textAlignment = .center
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        label.adjustsFontForContentSizeCategory = true
        contentView.addSubview(label)
        label.snp.makeConstraints { make in
            let padding: CGFloat = 12
            make.edges.equalToSuperview().inset(padding)
            // Keep the count footer's space unless the timestamp needs more room.
            make.height.greaterThanOrEqualTo(Self.minimumHeight - 2 * padding).priority(999)
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        label.text = nil
    }

    func set(date: Date) {
        let parser = TextParser()
        // Follow the note footnote preference without dropping below the former 12pt baseline.
        let baseFont = UIFont.systemFont(ofSize: max(12, parser.size.foot), weight: parser.weight.foot)
        label.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: baseFont, compatibleWith: traitCollection)
        label.text = parser.formatDateFooter(withDate: date)
    }
}
