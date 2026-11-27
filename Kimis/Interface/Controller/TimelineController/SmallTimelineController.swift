//
//  SmallTimelineController.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/6.
//

import UIKit

class SmallTimelineController: TimelineController {
    let postButton = PostButton()

    private let loadingIndicator = UIActivityIndicatorView()
    private lazy var loadingItem = UIBarButtonItem(customView: loadingIndicator)

    override func viewDidLoad() {
        super.viewDidLoad()

        view.addSubview(postButton)
        postButton.dropShadow(ofColor: .black, radius: 4, offset: .zero, opacity: 0.1)
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let bounds = view.bounds
        let postButtonSize = CGSize(width: 62, height: 62)
        let postButtonPadding: CGFloat = 12
        postButton.frame = CGRect(
            x: bounds.width - postButtonSize.width - postButtonPadding - view.safeAreaInsets.right,
            y: bounds.height - postButtonSize.height - postButtonPadding - view.safeAreaInsets.bottom,
            width: postButtonSize.width,
            height: postButtonSize.height,
        )
    }

    override func setFeedUpdating(_ updating: Bool) {
        if updating {
            loadingIndicator.startAnimating()
            navigationItem.rightBarButtonItem = loadingItem
        } else {
            navigationItem.rightBarButtonItem = nil
            loadingIndicator.stopAnimating()
        }
    }
}
