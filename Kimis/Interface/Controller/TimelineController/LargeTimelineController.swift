//
//  LargeTimelineController.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/6.
//

import UIKit

class LargeTimelineController: TimelineController, LLNavControllerAttachable {
    private let loadingIndicator = UIActivityIndicatorView()

    override var feedBottomInset: CGFloat { 100 }

    override func setFeedUpdating(_ updating: Bool) {
        if updating {
            loadingIndicator.startAnimating()
        } else {
            loadingIndicator.stopAnimating()
        }
    }

    func createRightBarView() -> UIView? {
        loadingIndicator
    }

    func determineRightBarWidth() -> CGFloat? {
        30
    }
}
