//
//  TimelineFeedView+Guider.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/12/5.
//

import Combine
import UIKit

extension TimelineFeedView {
    func presentNewItemGuider() {
        if guider?.button.allTargets.isEmpty ?? false {
            guider?.button.defaultButton()
            guider?.button.addTarget(self, action: #selector(guiderButtonTapped), for: .touchUpInside)
        }
        withMainActor(delay: 0.2) { self.guider?.present() }
    }

    @objc private func guiderButtonTapped() {
        scrollToTop()
    }

    func updateGuiderCount() {
        guard isActive, let guider, guider.count > 0 else { return }

        var decisionIndex: Int?

        var contentShift: CGFloat = 0
        if parentViewController?.edgesForExtendedLayout.contains(.top) ?? false,
           let safeHeight = superview?.safeAreaInsets.top
        {
            contentShift += safeHeight
        }
        for item in visibleRows {
            let rect = rowRect(at: item)
            guard rect.minY >= scrollView.bounds.minY + contentShift else { continue }
            decisionIndex = item
            break
        }

        guard let decisionIndex else { return }

        let row = decisionIndex
        var count = 0
        if row > 0 {
            for ctx in context.prefix(row) where !ctx.kind.isSupplymentKind && ctx.countsTowardTimelineUnread {
                count += 1
            }
        }
        guider.count = count
    }
}

extension NoteTableView {
    class NewItemGuider: UIView {
        override var intrinsicContentSize: CGSize {
            CGSize(width: 48, height: 24)
        }

        let wrapper: UIVisualEffectView = {
            let effect = UIBlurEffect(style: .systemThinMaterial)
            return .init(effect: effect)
        }()

        let icon = UIImageView()
        let label = UILabel()
        let button = UIButton()

        private var _realCount: Int = 0 {
            didSet {
                guard _realCount != oldValue else { return }
                updateCount()
            }
        }

        var count: Int {
            set { _realCount = min(newValue, _realCount) }
            get { _realCount }
        }

        func setCountMax(_ cnt: Int, appending: Bool = false) {
            _realCount = cnt + (appending ? _realCount : 0)
        }

        override init(frame _: CGRect) {
            super.init(frame: .zero)

            wrapper.backgroundColor = .white.withAlphaComponent(0.5)
            wrapper.alpha = 0
            addSubview(wrapper)

            wrapper.snp.makeConstraints { make in
                make.top.equalToSuperview().offset(-50)
                make.centerX.equalToSuperview()
                make.width.equalTo(self.intrinsicContentSize.width)
                make.height.equalTo(self.intrinsicContentSize.height)
            }

            wrapper.contentView.addSubview(icon)
            wrapper.contentView.addSubview(label)

            icon.tintColor = .accent
            icon.contentMode = .scaleAspectFit
            icon.image = UIImage(systemName: "arrow.up")
            icon.snp.makeConstraints { make in
                make.centerY.equalToSuperview()
                make.left.equalToSuperview().offset(8)
                make.width.height.equalTo(12)
            }

            label.font = .monospacedDigitSystemFont(ofSize: 14, weight: .regular)
            label.textColor = .accent
            label.textAlignment = .center
            label.snp.makeConstraints { make in
                make.right.equalToSuperview().offset(-8)
                make.left.equalTo(icon.snp.right).offset(0)
                make.top.bottom.equalToSuperview()
            }

            wrapper.contentView.addSubview(button)
            button.snp.makeConstraints { make in
                make.edges.equalToSuperview()
            }
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError()
        }

        override func layoutSubviews() {
            super.layoutSubviews()

            wrapper.clipsToBounds = true
            wrapper.layer.cornerRadius = min(bounds.width, bounds.height) / 2
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil {
                UIView.performWithoutAnimation {
                    updateCount()
                }
            }
        }

        func updateCount() {
            guard count > 0 else {
                label.text = ""
                dismiss()
                return
            }
            let text = count > 99 ? "++" : String(count)
            guard label.text != text else { return }
            if window != nil, wrapper.alpha == 1, label.text?.isEmpty == false,
               UIView.areAnimationsEnabled, !UIAccessibility.isReduceMotionEnabled
            {
                UIView.transition(
                    with: label,
                    duration: 0.15,
                    options: [.transitionCrossDissolve, .beginFromCurrentState],
                    animations: { self.label.text = text },
                    completion: nil,
                )
            } else {
                label.text = text
            }
        }

        func present() {
            if count <= 0 {
                dismiss()
                return
            }
            withUIKitAnimation { [self] in
                wrapper.snp.updateConstraints { make in
                    make.top.equalToSuperview().offset(0)
                }
                wrapper.alpha = 1
                layoutIfNeeded()
            }
        }

        func dismiss() {
            withUIKitAnimation { [self] in
                wrapper.snp.updateConstraints { make in
                    make.top.equalToSuperview().offset(-50)
                }
                wrapper.alpha = 0
                layoutIfNeeded()
            }
        }
    }
}
