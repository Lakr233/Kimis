import UIKit

/// Owns the rendered note, connectors and their interactions, independent of
/// the scroll view that mounts and reuses it.
class NoteRowPresenter: UIView {
    let container = UIView()

    required override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(container)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = IH.containerWidth(usingWidth: bounds.width)
        container.frame = CGRect(x: (bounds.width - width) / 2, y: 0, width: width, height: bounds.height)
    }

    func prepareForReuse() {
        setNeedsLayout()
    }

    func load(data _: NoteCell.Context) {
        setNeedsLayout()
    }
}
