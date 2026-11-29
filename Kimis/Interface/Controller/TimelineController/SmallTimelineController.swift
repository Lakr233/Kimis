//
//  SmallTimelineController.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/6.
//

import UIKit

class SmallTimelineController: TimelineController {
    override func viewDidLoad() {
        super.viewDidLoad()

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
        toolbarItems = [compose]
    }

    @objc private func composeNote() {
        ControllerRouting.pushing(tag: .post, referencer: self)
    }
}
