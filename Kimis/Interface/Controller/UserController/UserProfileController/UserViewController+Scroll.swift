//
//  UserViewController+Scroll.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/28.
//

import UIKit

extension UserViewController {
    func didScroll(toPosition: CGPoint) {
        let scrolledY = toPosition.y + tableView.adjustedContentInset.top
        if scrolledY < 0 {
            userView.bannerImageViewExtraHeight = abs(scrolledY)
        } else if userView.bannerImageViewExtraHeight > 0 {
            userView.bannerImageViewExtraHeight = 0
        }

        if toPosition.y > tableView.contentSize.height - tableView.frame.height - 10 {
            if !isLoadingNotes { updateNotes() }
        }

        var titleTextViewAlpha: CGFloat = scrolledY / 20
        if titleTextViewAlpha < 0 { titleTextViewAlpha = 0 }
        if titleTextViewAlpha > 1 { titleTextViewAlpha = 1 }
        if titleTextView.alpha != titleTextViewAlpha {
            titleTextView.alpha = titleTextViewAlpha
        }
    }
}
