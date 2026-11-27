//
//  NoteCell+Separator.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/18.
//

import UIKit

extension NoteCell {
    class Separator: NoteRowPresenter {
        let sep = UIView()

        required init(frame: CGRect) {
            super.init(frame: frame)
            container.addSubview(sep)
            sep.backgroundColor = .separator.withAlphaComponent(0.5)
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let bounds = container.bounds
            sep.frame = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height)
        }
    }
}
