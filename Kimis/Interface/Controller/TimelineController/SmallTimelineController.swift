//
//  SmallTimelineController.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/6.
//

import UIKit

class SmallTimelineController: TimelineController {
    private var usesComposeToolbar: Bool?

    private lazy var composeItem: UIBarButtonItem = {
        let title = NSLocalizedString("New Note", comment: "Compose button accessibility label")
        let compose = UIBarButtonItem(
            image: UIImage(systemName: "square.and.pencil"),
            style: .plain,
            target: self,
            action: #selector(composeNote),
        )
        compose.title = title
        compose.accessibilityLabel = title
        compose.tintColor = .accent
        return compose
    }()

    func updateComposePlacement(usesToolbar: Bool) {
        guard usesComposeToolbar != usesToolbar else { return }
        usesComposeToolbar = usesToolbar
        if usesToolbar {
            navigationItem.rightBarButtonItem = nil
            toolbarItems = [composeItem]
        } else {
            toolbarItems = nil
            navigationItem.rightBarButtonItem = composeItem
        }
    }

    @objc private func composeNote() {
        ControllerRouting.pushing(tag: .post, referencer: self)
    }
}
