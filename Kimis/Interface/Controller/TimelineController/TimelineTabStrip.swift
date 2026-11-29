import SnapKit
import Source
import UIKit

final class TimelineTabStrip: UIScrollView {
    private let stack = UIStackView()
    private var buttons: [TimelineSource.Endpoint: TimelineTabButton] = [:]

    var onSelect: ((TimelineSource.Endpoint) -> Void)?

    init() {
        super.init(frame: .zero)
        backgroundColor = .platformBackground
        contentInsetAdjustmentBehavior = .never
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        scrollsToTop = false

        stack.distribution = .fillEqually
        addSubview(stack)
        stack.snp.makeConstraints { make in
            make.edges.equalTo(contentLayoutGuide)
            make.height.equalTo(frameLayoutGuide)
            make.width.greaterThanOrEqualTo(frameLayoutGuide)
            make.width.equalTo(frameLayoutGuide).priority(.low)
        }
        snp.makeConstraints { make in
            make.height.greaterThanOrEqualTo(44)
            make.height.equalTo(44).priority(.high)
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func setEndpoints(_ endpoints: [TimelineSource.Endpoint]) {
        for button in stack.arrangedSubviews { button.removeFromSuperview() }
        buttons.removeAll()
        for endpoint in endpoints {
            let button = TimelineTabButton(title: endpoint.timelineTabTitle)
            button.addAction(UIAction { [weak self] _ in self?.onSelect?(endpoint) }, for: .touchUpInside)
            buttons[endpoint] = button
            stack.addArrangedSubview(button)
        }
    }

    func updateSelection(_ selected: TimelineSource.Endpoint?, animated: Bool) {
        for (endpoint, button) in buttons { button.isSelected = endpoint == selected }
        revealSelection(selected, animated: animated)
    }

    func revealSelection(_ selected: TimelineSource.Endpoint?, animated: Bool) {
        guard let selected, let button = buttons[selected] else { return }
        layoutIfNeeded()
        scrollRectToVisible(convert(button.bounds, from: button), animated: animated)
    }
}

private final class TimelineTabButton: UIButton {
    private let label = UILabel()
    private let underline = UIView()

    init(title: String) {
        super.init(frame: .zero)
        accessibilityLabel = title
        isAccessibilityElement = true
        isPointerInteractionEnabled = true

        label.text = title
        label.font = .preferredFont(forTextStyle: .headline)
        label.adjustsFontForContentSizeCategory = true
        label.textAlignment = .center
        label.isAccessibilityElement = false
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        addSubview(label)
        label.snp.makeConstraints { make in
            make.center.equalToSuperview()
            make.leading.greaterThanOrEqualToSuperview().offset(12)
            make.trailing.lessThanOrEqualToSuperview().offset(-12)
            make.top.greaterThanOrEqualToSuperview().offset(8)
            make.bottom.lessThanOrEqualToSuperview().offset(-8)
        }
        snp.makeConstraints { make in make.width.greaterThanOrEqualTo(44) }

        underline.backgroundColor = .accent
        underline.layer.cornerRadius = 1.5
        underline.isUserInteractionEnabled = false
        addSubview(underline)
        underline.snp.makeConstraints { make in
            make.centerX.equalToSuperview()
            make.width.equalTo(label.snp.width)
            make.bottom.equalToSuperview()
            make.height.equalTo(3)
        }
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override var isSelected: Bool { didSet { updateAppearance() } }

    private func updateAppearance() {
        label.textColor = isSelected ? .accent : .secondaryLabel
        underline.isHidden = !isSelected
        accessibilityTraits = isSelected ? [.button, .selected] : .button
    }
}

extension TimelineSource.Endpoint {
    var timelineTabTitle: String {
        switch self {
        case .home: NSLocalizedString("Home", comment: "Misskey Home timeline name and Home visibility option")
        case .local: NSLocalizedString("Local", comment: "Misskey Local timeline name")
        case .hybrid: NSLocalizedString("Social", comment: "Misskey Social (hybrid) timeline name combining Home and Local")
        case .global: NSLocalizedString("Global", comment: "Misskey Global timeline name")
        }
    }
}
