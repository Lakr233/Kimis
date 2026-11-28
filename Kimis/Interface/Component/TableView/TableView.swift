//
//  TableView.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/12/29.
//

import Combine
import UIKit

class TableView: UITableView {
    weak var source: Source? = Account.shared.source
    var cancellable = Set<AnyCancellable>()

    init() {
        super.init(frame: .zero, style: .plain)

        clipsToBounds = false

        backgroundColor = .clear
        separatorColor = .clear
        separatorStyle = .none

        estimatedRowHeight = 0
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func reloadData() {
        UIView.performWithoutAnimation {
            super.reloadData()

            if self.window != nil {
                setNeedsLayout()
                layoutIfNeeded()
            } else {
                print("[*] table view is calling reload when not visible, skip layout pass")
            }
        }
    }

    // Capture immediately before replacing row heights, not when work is queued.
    // Keep the top edge at the top; otherwise retain the first visible content row.
    func readingAnchor<ID>(identifying: (IndexPath) -> ID?) -> (id: ID, offset: CGFloat)? {
        let visibleTop = contentOffset.y + adjustedContentInset.top
        guard visibleTop > 0 else { return nil }
        for path in (indexPathsForVisibleRows ?? []).sorted(by: { $0.row < $1.row }) {
            let rect = rectForRow(at: path)
            if rect.maxY > visibleTop, let id = identifying(path) {
                return (id, visibleTop - rect.minY)
            }
        }
        return nil
    }

    func restoreReadingAnchor(at path: IndexPath, offset: CGFloat) {
        let rect = rectForRow(at: path)
        let top = -adjustedContentInset.top
        let bottom = max(top, contentSize.height + adjustedContentInset.bottom - bounds.height)
        let y = rect.minY + min(offset, max(0, rect.height - 1)) + top
        setContentOffset(CGPoint(x: contentOffset.x, y: min(max(top, y), bottom)), animated: false)
    }

    @objc
    var allowsFooterViewsToFloat: Bool {
        false
    }
}
