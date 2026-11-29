import Source
import UIKit

final class PopularUserCell: DiscoverCollectionCell {
    private static let horizontalPadding: CGFloat = 12

    private let preview = UserPreview()
    private var user: UserProfile?
    private var snapshot: UserPreview.Snapshot?
    private var renderedCategory: UIContentSizeCategory?

    override init(frame: CGRect) {
        super.init(frame: frame)
        preview.isUserInteractionEnabled = false
        preview.accessibilityElementsHidden = true
        contentView.addSubview(preview)
        preview.snp.makeConstraints { make in
            make.leading.trailing.equalToSuperview().inset(Self.horizontalPadding)
            make.top.bottom.equalToSuperview()
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func configure(user: UserProfile) {
        self.user = user
        snapshot = nil
        accessibilityLabel = user.name
        accessibilityValue = user.absoluteUsername
        setNeedsLayout()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        user = nil
        snapshot = nil
        preview.snapshot = nil
    }

    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        let attributes = layoutAttributes.copy() as! UICollectionViewLayoutAttributes
        if let snapshot = snapshot(forTileWidth: attributes.size.width) {
            attributes.size.height = max(60, ceil(snapshot.height))
        }
        return attributes
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let snapshot = snapshot(forTileWidth: contentView.bounds.width)
        if preview.snapshot !== snapshot {
            preview.snapshot = snapshot
        }
    }

    private func snapshot(forTileWidth tileWidth: CGFloat) -> UserPreview.Snapshot? {
        let width = tileWidth - 2 * Self.horizontalPadding
        guard width > UserPreview.defaultAvatarSize + IH.preferredPadding(usingWidth: width), let user else { return nil }
        let category = traitCollection.preferredContentSizeCategory
        if let snapshot, snapshot.width == width, renderedCategory == category { return snapshot }
        let snapshot = UserPreview.Snapshot(usingWidth: width, user: user, contentSizeCategory: category)
        self.snapshot = snapshot
        renderedCategory = category
        return snapshot
    }
}
