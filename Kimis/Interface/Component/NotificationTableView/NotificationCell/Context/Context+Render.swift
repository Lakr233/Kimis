//
//  Context+Render.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/30.
//

import Source
import UIKit

extension NotificationCell.Context {
    func renderLayout(usingWidth width: CGFloat, source: Source?, contentSizeCategory: UIContentSizeCategory) {
        // this is not thread safe impl, setting snapshot = nil may result empty cell
        let containerWidth = IH.containerWidth(usingWidth: width)
        switch kind {
        case .main:
            if let row {
                let snapshot = NotificationCell.MainCell.Snapshot(
                    usingWidth: containerWidth,
                    rendering: row,
                    source: source,
                    contentSizeCategory: contentSizeCategory,
                )
                cellHeight = snapshot.height
                self.snapshot = snapshot
            }
        case .separator: break
        case .progress: break
        case .unsupported: break
        }
    }
}
