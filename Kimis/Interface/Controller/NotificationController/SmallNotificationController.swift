//
//  SmallNotificationController.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/30.
//

import Combine
import UIKit

class SmallNotificationController: NotificationController {
    let indicator: UIActivityIndicatorView = {
        let view = UIActivityIndicatorView()
        view.hidesWhenStopped = true
        view.isHidden = true
        return view
    }()

    @DefaultButton(icon: .fluent(.checkmark_filled))
    var checker: UIButton

    let rightBarView = UIView()

    override func viewDidLoad() {
        super.viewDidLoad()

        rightBarView.addSubview(indicator)
        rightBarView.addSubview(checker)

        checker.addTarget(self, action: #selector(markNewestAsRead), for: .touchUpInside)
        checker.tintColor = .accent

        checker.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
        indicator.snp.makeConstraints { make in
            make.center.equalToSuperview()
        }
        rightBarView.snp.makeConstraints { make in
            make.width.equalTo(30)
            make.height.equalTo(30).priority(.low)
        }
        let item = UIBarButtonItem(customView: rightBarView)
        if let navigation = navigationController as? CompactRootNavigationController {
            navigation.setRootSupplementaryItems([item], for: self)
        } else {
            navigationItem.rightBarButtonItem = item
        }

        source?.notifications.$updating
            .removeDuplicates()
            .debounce(for: .seconds(0.1), scheduler: DispatchQueue.global())
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                if value {
                    self?.startAnimating()
                } else {
                    self?.stopAnimating()
                }
            }
            .store(in: &tableView.cancellable)
    }

    func startAnimating() {
        checker.isHidden = true
        indicator.isHidden = false
        indicator.startAnimating()
    }

    func stopAnimating() {
        checker.isHidden = false
        indicator.isHidden = true
        indicator.stopAnimating()
    }
}
