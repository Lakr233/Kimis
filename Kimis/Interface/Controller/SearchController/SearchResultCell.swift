import Source
import UIKit

final class SearchResultCell: UITableViewCell {
    static let reuseIdentifier = "SearchResultCell"

    private let avatar = AvatarView()
    private let name = UILabel()
    private let subtitle = UILabel()
    private let separator = UIView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .systemBackground
        isAccessibilityElement = true
        accessibilityTraits = .button
        name.font = .preferredFont(forTextStyle: .headline)
        name.adjustsFontForContentSizeCategory = true
        name.numberOfLines = 0
        subtitle.adjustsFontForContentSizeCategory = true
        subtitle.textColor = .secondaryLabel
        let labels = UIStackView(arrangedSubviews: [name, subtitle])
        labels.axis = .vertical
        labels.spacing = 2
        let row = UIStackView(arrangedSubviews: [avatar, labels])
        row.alignment = .top
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        separator.backgroundColor = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        contentView.addSubview(separator)
        #if targetEnvironment(macCatalyst)
            let column = SearchReadingColumn.addGuide(to: contentView)
            let leading = row.leadingAnchor.constraint(equalTo: column.leadingAnchor)
            let trailing = row.trailingAnchor.constraint(equalTo: column.trailingAnchor)
        #else
            let leading = row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16)
            let trailing = row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16)
        #endif
        NSLayoutConstraint.activate([
            avatar.widthAnchor.constraint(equalToConstant: 32),
            avatar.heightAnchor.constraint(equalToConstant: 32),
            leading,
            trailing,
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
            separator.leadingAnchor.constraint(equalTo: labels.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            separator.topAnchor.constraint(equalTo: contentView.topAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1 / max(traitCollection.displayScale, 1)),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func configure(_ hit: SearchHit, kind: SearchResults.Kind, separator showsSeparator: Bool) {
        name.text = hit.name
        if hit.hasContentWarning {
            if let warning = hit.subtitle, !warning.isEmpty {
                subtitle.text = String.localizedStringWithFormat(NSLocalizedString("Content warning: %@", comment: "Search result preview for a note with a content warning; %@ is the warning"), warning)
            } else {
                subtitle.text = NSLocalizedString("Content hidden", comment: "Placeholder for hidden note content")
            }
        } else {
            subtitle.text = hit.subtitle
        }
        subtitle.font = .preferredFont(forTextStyle: kind == .users ? .subheadline : .body)
        subtitle.numberOfLines = kind == .users ? 0 : 2
        subtitle.isHidden = subtitle.text?.isEmpty != false
        avatar.loadImage(with: .init(url: hit.avatarURL, blurHash: hit.avatarBlurHash))
        separator.isHidden = !showsSeparator
        accessibilityLabel = [kind.rowType, name.text, subtitle.text].compactMap { $0 }.joined(separator: ", ")
    }
}
