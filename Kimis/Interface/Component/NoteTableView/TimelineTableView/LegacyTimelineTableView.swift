import UIKit

/// Default vertical backend. Other NoteTableView screens keep their own behavior.
final class LegacyTimelineTableView: NoteTableView {
    override var showsEmptyFooter: Bool { false }
    var shouldYieldPanToPager: ((UIPanGestureRecognizer) -> Bool)?

    init() {
        super.init(option: .init(useBuiltinRender: false))
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer, shouldYieldPanToPager?(panGestureRecognizer) == true {
            return false
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { renderVisibleCellAndUpdate() }
    }

    func applyPatch(_ rows: [NoteCell.Context]) {
        dataUpdateLock.lock()
        defer { dataUpdateLock.unlock() }
        let recordedOffset = contentOffset
        UIView.performWithoutAnimation {
            beginUpdates()
            for change in rows.difference(from: context) {
                switch change {
                case let .insert(offset, _, _):
                    insertRows(at: [IndexPath(row: offset, section: 0)], with: .none)
                case let .remove(offset, _, _):
                    deleteRows(at: [IndexPath(row: offset, section: 0)], with: .none)
                }
            }
            context = rows
            endUpdates()
            updateAndReconfigureVisibleCells()
        }
        contentOffset = recordedOffset
        setNeedsLayout()
        layoutIfNeeded()
        layoutSubviews()
    }
}
