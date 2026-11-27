//
//  NoteCell+Pinned.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/18.
//

import Combine
import UIKit

extension NoteCell {
    class PinnedCell: MainCell {
        required init(frame: CGRect) {
            super.init(frame: frame)

            preview.pinned = true
        }
    }
}
