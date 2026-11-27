//
//  SmallTimelineController.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/6.
//

import UIKit

class SmallTimelineController: TimelineController {
    let postButton = PostButton()

    override func viewDidLoad() {
        super.viewDidLoad()

        view.addSubview(postButton)
        postButton.dropShadow(ofColor: .black, radius: 4, offset: .zero, opacity: 0.1)
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        layoutPostButton()
    }

    func layoutPostButton() {
        postButton.isHidden = (tabBarController as? TabBarController)?.isUsingClosedDuoRail == true
        guard !postButton.isHidden else { return }

        let bounds = view.bounds
        let safeArea = view.safeAreaLayoutGuide.layoutFrame
        let railButtonSize: CGFloat = 48
        if bounds.maxX - safeArea.maxX >= railButtonSize,
           let tabs = tabBarController as? TabBarController,
           let rail = tabs.nativeRightTabRailFrame()
        {
            let railFrame = view.convert(rail, from: tabs.view)
            let frame = CGRect(
                x: railFrame.midX - railButtonSize / 2,
                y: railFrame.minY - 12 - railButtonSize,
                width: railButtonSize,
                height: railButtonSize,
            )
            if frame.minX >= safeArea.maxX, frame.minY >= safeArea.minY, bounds.contains(frame) {
                postButton.frame = frame
                return
            }
        }

        let postButtonSize = CGSize(width: 62, height: 62)
        let postButtonPadding: CGFloat = 12
        postButton.frame = CGRect(
            x: bounds.width - postButtonSize.width - postButtonPadding - view.safeAreaInsets.right,
            y: bounds.height - postButtonSize.height - postButtonPadding - view.safeAreaInsets.bottom,
            width: postButtonSize.width,
            height: postButtonSize.height,
        )
    }
}
