//
//  LargeTimelineController.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/6.
//

import UIKit

class LargeTimelineController: TimelineController, LLNavControllerAttachable {
    #if targetEnvironment(macCatalyst)
        override var keepsFeedTabsPinned: Bool { true }
    #else
        override var extendsFeedToTopEdge: Bool { true }
    #endif

    func collapsesRootNavigationBar() -> Bool { true }
}
