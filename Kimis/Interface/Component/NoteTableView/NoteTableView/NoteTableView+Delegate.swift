//
//  NoteTableView+Delegate.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/18.
//

import UIKit

extension NoteTableView: UITableViewDelegate, UITableViewDataSource {
    func retainContext(atIndexPath indexPath: IndexPath) -> NoteCell.Context? {
        assert(Thread.isMainThread)
        return context[safe: indexPath.row]
    }

    func numberOfSections(in _: UITableView) -> Int {
        1
    }

    func tableView(_: UITableView, numberOfRowsInSection _: Int) -> Int {
        context.count
    }

    func tableView(_: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let data = retainContext(atIndexPath: indexPath) else {
            assertionFailure()
            return .init()
        }
        guard let cell = dequeueReusableCell(withIdentifier: data.kind.cellId, for: indexPath) as? NoteCell else {
            assertionFailure()
            return .init()
        }
        cell.load(data: data)
        return cell
    }

    func tableView(_: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        guard let data = retainContext(atIndexPath: indexPath) else {
            assertionFailure()
            return 0
        }
        return data.cellHeight
    }

    func tableView(_: UITableView, didSelectRowAt indexPath: IndexPath) {
        withMainActor(delay: 0.1) {
            self.deselectRow(at: indexPath, animated: true)
        }
        guard let data = retainContext(atIndexPath: indexPath),
              let noteId = data.noteId
        else {
            return
        }
        source?.timeline.pointOfInterest = data.noteId
        didSelect(noteId)
    }

    func tableView(_: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        (cell as? NoteCell)?.setDisplaying(true)
        if let id = retainContext(atIndexPath: indexPath)?.noteId {
            displayingCells.insert(id)
        }
    }

    func tableView(_: UITableView, didEndDisplaying cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        (cell as? NoteCell)?.setDisplaying(false)
        if let id = retainContext(atIndexPath: indexPath)?.noteId {
            displayingCells.remove(id)
        }
    }

    var itemCount: Int {
        var count = 0
        for item in context where !item.kind.isSupplymentKind {
            count += 1
        }
        return count
    }

    private var focalNoteDate: Date? {
        guard let row = context.first(where: { $0.kind == .full }),
              let snapshot = row.snapshot as? NoteCell.FullCell.Snapshot,
              snapshot.noteSnapshot.note.noteId == row.noteId
        else { return nil }
        return snapshot.noteSnapshot.note.date
    }

    func tableView(_: UITableView, viewForFooterInSection _: Int) -> UIView? {
        if option.showsFocalNoteTimestamp {
            guard let date = focalNoteDate,
                  let footer = dequeueReusableHeaderFooterView(
                      withIdentifier: NoteTimestampFooterView.identifier,
                  ) as? NoteTimestampFooterView
            else { return nil }
            footer.set(date: date)
            return footer
        }

        let count = itemCount
        guard count > 0 || showsEmptyFooter else { return nil }
        guard let footer = dequeueReusableHeaderFooterView(
            withIdentifier: FooterCountView.identifier,
        ) as? FooterCountView else {
            return nil
        }
        footer.set(title: count > 0 ? String.localizedStringWithFormat(NSLocalizedString("%lld notes", comment: "Pluralized count of notes"), Int64(count)) : NSLocalizedString("Nothing Here", comment: "Empty state footer when a list has no items"))
        return footer
    }

    func tableView(_: UITableView, heightForFooterInSection _: Int) -> CGFloat {
        if option.showsFocalNoteTimestamp {
            return focalNoteDate == nil ? .leastNormalMagnitude : UITableView.automaticDimension
        }
        if !showsEmptyFooter, !context.contains(where: { !$0.kind.isSupplymentKind }) {
            return .leastNormalMagnitude
        }
        return FooterCountView.footerHeight
    }

    func tableView(_ tableView: UITableView, estimatedHeightForFooterInSection section: Int) -> CGFloat {
        let height = self.tableView(tableView, heightForFooterInSection: section)
        return height == UITableView.automaticDimension ? NoteTimestampFooterView.minimumHeight : height
    }
}
