//
//  UserViewController+LLNav.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/29.
//

import UIKit

extension UserViewController: LLNavControllerAttachable {
    private var scrolledOffset: CGFloat {
        tableView.contentOffset.y + tableView.adjustedContentInset.top
    }

    func determineTransparentRequest() -> Bool {
        scrolledOffset <= 0
    }

    func determineTitleShouldShow() -> Bool {
        scrolledOffset > 0
    }
}
