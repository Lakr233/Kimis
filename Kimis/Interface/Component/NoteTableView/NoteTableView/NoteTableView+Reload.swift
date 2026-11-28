//
//  NoteTableView+Reload.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/22.
//

import Combine
import UIKit

extension NoteTableView {
    func requestReload(toTarget target: [NoteCell.Context], contentSizeCategory: UIContentSizeCategory) {
        dataUpdateLock.lock()
        defer { dataUpdateLock.unlock() }
        assert(Thread.isMainThread)
        let anchor = renderedContentSizeCategory != contentSizeCategory ? readingAnchor { path -> NoteCell.Context? in
            guard let row = retainContext(atIndexPath: path), row.noteId != nil else { return nil }
            return row
        } : nil
        renderedContentSizeCategory = contentSizeCategory
        context = target
        reloadData()
        if let anchor, let row = target.firstIndex(where: { $0.noteId == anchor.id.noteId && $0.kind == anchor.id.kind }) {
            restoreReadingAnchor(at: IndexPath(row: row, section: 0), offset: anchor.offset)
        }
    }
}
