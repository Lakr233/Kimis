//
//  NoteCell.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/18.
//

import UIKit

/// UITableView host for the same row content used by the timeline list.
final class NoteCell: TableViewCell {
    private var presenter: NoteRowPresenter?
    private var presenterKind: CellKind?
    private var isDisplaying = false
    private var noteID: String?
    private var timelineID: Context.TimelineID?

    override var canBecomeFocused: Bool {
        presenterKind != .separator && presenterKind != .progress && presenterKind != .timelineGap && super.canBecomeFocused
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        presenter?.frame = contentView.bounds
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        setDisplaying(false)
        presenter?.prepareForReuse()
        noteID = nil
        timelineID = nil
        setNeedsLayout()
    }

    func setDisplaying(_ displaying: Bool) {
        isDisplaying = displaying
        presenter?.setDisplaying(displaying)
    }

    func refreshImageVisibility() { presenter?.refreshImageVisibility() }

    var timelinePresenter: NoteRowPresenter? { presenter }

    func load(data: Context) {
        if presenterKind != data.kind {
            presenter?.prepareForReuse()
            presenter?.removeFromSuperview()
            let view = data.kind.presenter.init(frame: contentView.bounds)
            presenter = view
            presenterKind = data.kind
            contentView.addSubview(view)
        } else if noteID != data.noteId || timelineID != data.timelineID {
            presenter?.prepareForReuse()
        }
        noteID = data.noteId
        timelineID = data.timelineID
        presenter?.load(data: data)
        presenter?.setDisplaying(isDisplaying)
        setNeedsLayout()
    }
}
