//
//  AttachmentDrivePicker+Footer.swift
//  Kimis
//
//  Created by Lakr Aream on 2023/1/9.
//

import Combine
import UIKit

extension AttachmentDrivePicker {
    class LoadMoreFooterButton: UICollectionReusableView {
        static let cellId = "FooterView"
        static let buttonSize = CGSize(width: 233, height: 50)

        let button = UIButton()
        let indicator = UIActivityIndicatorView()

        private var loadingSubscription: AnyCancellable?
        weak var picker: AttachmentDrivePicker? {
            didSet {
                guard oldValue !== picker || loadingSubscription == nil else { return }
                loadingSubscription = picker?.$loading
                    .removeDuplicates()
                    .sink { [weak self] loading in
                        if loading {
                            self?.startAnimating()
                        } else {
                            self?.stopAnimating()
                        }
                    }
            }
        }

        override func prepareForReuse() {
            super.prepareForReuse()
            picker = nil
            stopAnimating()
        }

        override init(frame: CGRect) {
            super.init(frame: frame)

            button.layer.cornerRadius = IH.contentCornerRadius
            button.backgroundColor = .accent.withAlphaComponent(0.1)
            addSubview(button)
            button.setTitle(NSLocalizedString("Load More", comment: "Footer button to load more Drive files"), for: .normal)
            button.setTitleColor(.accent, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 16, weight: .bold)
            button.addTarget(self, action: #selector(buttonTapped), for: .touchUpInside)
            button.snp.makeConstraints { make in
                make.center.equalToSuperview()
                make.width.equalTo(Self.buttonSize.width)
                make.height.equalTo(Self.buttonSize.height)
            }

            addSubview(indicator)
            indicator.snp.makeConstraints { make in
                make.center.equalToSuperview()
            }
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError()
        }

        @objc func buttonTapped() {
            guard let picker else { return }
            picker.loadMore()
        }

        func startAnimating() {
            button.alpha = 0
            indicator.startAnimating()
        }

        func stopAnimating() {
            button.alpha = 1
            indicator.stopAnimating()
        }
    }
}
