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

    override var canBecomeFocused: Bool {
        presenterKind != .separator && presenterKind != .progress && super.canBecomeFocused
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        presenter?.frame = contentView.bounds
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        presenter?.prepareForReuse()
        setNeedsLayout()
    }

    func load(data: Context) {
        if presenterKind != data.kind {
            presenter?.prepareForReuse()
            presenter?.removeFromSuperview()
            let view = data.kind.presenter.init(frame: contentView.bounds)
            presenter = view
            presenterKind = data.kind
            contentView.addSubview(view)
        }
        presenter?.load(data: data)
        setNeedsLayout()
    }
}
