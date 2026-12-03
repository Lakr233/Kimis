//
//  LargeNotificationController.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/30.
//

import Combine
import UIKit

class LargeNotificationController: NotificationController, LLNavControllerAttachable, LLNavScrollableRoot {
    var rootHeaderScrollView: UIScrollView { tableView }

    let indicator: UIActivityIndicatorView = {
        let view = UIActivityIndicatorView()
        view.hidesWhenStopped = true
        view.isHidden = true
        return view
    }()

    @DefaultButton(icon: .fluent(.checkmark_filled))
    var checker: UIButton

    let barView = UIView()

    #if targetEnvironment(macCatalyst)
        static var markAllReadTitle: String {
            NSLocalizedString("Mark All as Read", comment: "Notification toolbar action")
        }

        @objc private func markFromToolbar() {
            guard let wrapper = navigationController?.parent as? LLNavController,
                  wrapper.macToolbar?.canUsePageActions == true else { return }
            markNewestAsRead()
        }
    #endif

    override func viewDidLoad() {
        super.viewDidLoad()
        #if !targetEnvironment(macCatalyst)
            tableView.contentInset = .init(top: -1, left: 0, bottom: 0, right: 0)
        #endif
        barView.addSubview(indicator)
        barView.addSubview(checker)

        #if targetEnvironment(macCatalyst)
            var configuration = UIButton.Configuration.bordered()
            configuration.image = UIImage(systemName: "checkmark")
            configuration.contentInsets = .zero
            checker.configuration = configuration
            checker.accessibilityLabel = Self.markAllReadTitle
            checker.addTarget(self, action: #selector(markFromToolbar), for: .touchUpInside)
        #else
            checker.addTarget(self, action: #selector(markNewestAsRead), for: .touchUpInside)
            checker.tintColor = .accent
        #endif

        checker.snp.makeConstraints { make in
            make.centerY.equalToSuperview()
            make.right.equalToSuperview()
            make.width.equalTo(30)
            make.height.equalTo(30)
        }

        indicator.snp.makeConstraints { make in
            make.right.equalTo(checker.snp.left).offset(-10)
            make.centerY.equalToSuperview()
        }

        source?.notifications.$updating
            .removeDuplicates()
            .debounce(for: .seconds(0.1), scheduler: DispatchQueue.global())
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                if value {
                    self?.indicator.startAnimating()
                } else {
                    self?.indicator.stopAnimating()
                }
            }
            .store(in: &tableView.cancellable)
    }

    func determineRightBarWidth() -> CGFloat? {
        100
    }

    func createRightBarView() -> UIView? {
        barView
    }
}
