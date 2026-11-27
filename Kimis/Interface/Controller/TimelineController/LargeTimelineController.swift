//
//  LargeTimelineController.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/6.
//

import UIKit

class LargeTimelineController: TimelineController, LLNavControllerAttachable {
    override var extendsFeedToTopEdge: Bool { true }

    func collapsesRootNavigationBar() -> Bool { true }
}
