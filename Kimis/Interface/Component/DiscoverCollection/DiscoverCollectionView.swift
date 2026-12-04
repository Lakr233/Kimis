import UIKit

/// Shared by the two Discover destinations, not the search results or profile lists.
final class DiscoverCollectionView: UICollectionView {
    var footerText = "" { didSet { updateVisibleFooters() } }
    var isUpdating = false { didSet { updateVisibleFooters() } }

    init() {
        let layout = UICollectionViewCompositionalLayout { _, environment in
            let section = Self.gridSection(in: environment)
            section.boundarySupplementaryItems = [NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(DiscoverCollectionFooter.height)),
                elementKind: UICollectionView.elementKindSectionFooter,
                alignment: .bottom,
            )]
            return section
        }
        super.init(frame: .zero, collectionViewLayout: layout)
        backgroundColor = .clear
        alwaysBounceVertical = true
        allowsFocus = true
        register(DiscoverCollectionFooter.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionFooter, withReuseIdentifier: DiscoverCollectionFooter.reuseIdentifier)
    }

    /// Shared sizing for Discover destinations and the inline Search sections.
    static func gridSection(
        in environment: NSCollectionLayoutEnvironment,
        bottomInset: CGFloat = 0,
        sideInset: CGFloat = 16,
    ) -> NSCollectionLayoutSection {
        let spacing: CGFloat = 12
        let minimumTileWidth: CGFloat = 220
        let width = environment.container.effectiveContentSize.width
        let traits = environment.traitCollection
        let columns = traits.preferredContentSizeCategory.isAccessibilityCategory ? 1
            : min(4, max(1, Int((width - 2 * sideInset + spacing) / (minimumTileWidth + spacing))))
        let height = NSCollectionLayoutDimension.estimated(64)
        let tileWidth = max(1, floor((width - 2 * sideInset - CGFloat(columns - 1) * spacing) / CGFloat(columns)))
        let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .absolute(tileWidth), heightDimension: height))
        let group = NSCollectionLayoutGroup.horizontal(
            layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: height),
            repeatingSubitem: item,
            count: columns,
        )
        group.interItemSpacing = .fixed(spacing)
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = .init(top: 8, leading: sideInset, bottom: bottomInset, trailing: sideInset)
        section.interGroupSpacing = 8
        return section
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.preferredContentSizeCategory != previousTraitCollection?.preferredContentSizeCategory {
            collectionViewLayout.invalidateLayout()
            visibleCells.forEach { $0.setNeedsLayout() }
        }
    }

    func footer(at indexPath: IndexPath) -> UICollectionReusableView {
        let footer = dequeueReusableSupplementaryView(
            ofKind: UICollectionView.elementKindSectionFooter,
            withReuseIdentifier: DiscoverCollectionFooter.reuseIdentifier,
            for: indexPath,
        ) as! DiscoverCollectionFooter
        footer.configure(text: footerText, updating: isUpdating)
        return footer
    }

    private func updateVisibleFooters() {
        for case let footer as DiscoverCollectionFooter in visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionFooter) {
            footer.configure(text: footerText, updating: isUpdating)
        }
    }
}

class DiscoverCollectionCell: UICollectionViewCell {
    var onSelect: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func updateConfiguration(using state: UICellConfigurationState) {
        super.updateConfiguration(using: state)
        var background = UIBackgroundConfiguration.clear()
        background.cornerRadius = IH.contentCornerRadius
        background.backgroundColor = state.isHighlighted || state.isFocused ? .tertiarySystemFill : .quaternarySystemFill
        backgroundConfiguration = background
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        onSelect = nil
        accessibilityLabel = nil
        accessibilityValue = nil
    }

    override func accessibilityActivate() -> Bool {
        guard let onSelect else { return false }
        onSelect()
        return true
    }
}

private final class DiscoverCollectionFooter: UICollectionReusableView {
    static let reuseIdentifier = "DiscoverCollectionFooter"
    static let height = FooterCountView.footerHeight + 100

    private let label = UILabel()
    private let progress = ProgressFooterView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.textAlignment = .center
        label.textColor = .secondaryLabel
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        addSubview(label)
        label.snp.makeConstraints { make in
            make.top.equalToSuperview()
            make.leading.trailing.equalToSuperview().inset(12)
            make.height.equalTo(FooterCountView.footerHeight)
        }

        addSubview(progress)
        progress.snp.makeConstraints { make in
            make.top.equalTo(label.snp.bottom)
            make.leading.trailing.bottom.equalToSuperview()
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        label.text = nil
        progress.stopAnimate()
    }

    func configure(text: String, updating: Bool) {
        label.text = text
        if updating { progress.animate() } else { progress.stopAnimate() }
    }
}
