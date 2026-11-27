//
//  TimelineTableView.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/17.
//

import Combine
import Source
import UIKit

class TimelineTableView: NoteTableView {
    let _dataBuildQueue = DispatchQueue(label: "wiki.qaq.note.table.builder")
    let timeline: TimelineSource
    let pullToRefresh = UIRefreshControl()
    private(set) var isActive = false
    private var nextPageRequestTime: TimeInterval = 0
    private let viewportOwner = UUID()
    private var pendingViewport: TimelineSource.Viewport?
    private var renderedWidth: CGFloat = 0
    private var isFetchProgressVisible = false
    @Published private(set) var defersPagerUpdates = false
    private var needsRenderAfterPaging = false

    struct PatchReuslt: Equatable {
        let order: Int
        let context: [NoteCell.Context]
    }

    static let initialPatchOrder = Int.min

    @Published var patchResult: PatchReuslt = .init(order: initialPatchOrder, context: []) {
        didSet { assert(Thread.isMainThread) }
    }

    // TimelineFeedStatusView is the only empty/loading/error presentation.
    override var showsEmptyFooter: Bool { false }

    override var context: [NoteCell.Context] {
        get { [NoteCell.Context(kind: .separator)] + patchResult.context }
        set { assertionFailure() }
    }

    var shouldYieldPanToPager: ((UIPanGestureRecognizer) -> Bool)?
    var onViewportScroll: ((TimelineTableView) -> Void)?
    var guider: NewItemGuider?

    init(timeline: TimelineSource) {
        self.timeline = timeline
        super.init(option: .init(useBuiltinRender: false))
        contentInsetAdjustmentBehavior = .never
        alwaysBounceVertical = true
        scrollsToTop = false
        refreshControl = pullToRefresh
        pullToRefresh.addTarget(self, action: #selector(refreshControlValueChanged), for: .valueChanged)
        createPublishers()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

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

    override func layoutSubviews() {
        if layoutWidth > 0, layoutWidth != bounds.width, pendingViewport == nil {
            pendingViewport = viewportSnapshot()
        }
        super.layoutSubviews()
    }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        if !active, timeline.viewport?.owner == viewportOwner || timeline.viewport == nil {
            rememberViewport()
        }
        isActive = active
        scrollsToTop = active
        if active { prepareStoredViewport() }
    }

    func prepareStoredViewport() {
        guard let viewport = timeline.viewport, viewport.owner != viewportOwner else { return }
        pendingViewport = viewport
        restorePendingViewport()
    }

    func setPagerUpdatesDeferred(_ deferred: Bool) {
        guard defersPagerUpdates != deferred else { return }
        defersPagerUpdates = deferred
        if !deferred, needsRenderAfterPaging {
            needsRenderAfterPaging = false
            refreshCaller.send(true)
        }
    }

    func canApplyPagerUpdate() -> Bool {
        guard defersPagerUpdates else { return true }
        needsRenderAfterPaging = true
        return false
    }

    func didScrollVertically() {
        guard isActive, window != nil else { return }
        if isDragging || isDecelerating { pendingViewport = nil }
        onViewportScroll?(self)
        guard isDragging || isDecelerating, !timeline.updating, !patchResult.context.isEmpty,
              contentOffset.y >= -adjustedContentInset.top else { return }
        if isDragging, panGestureRecognizer.velocity(in: self).y > 0 { return }
        let bottom = contentSize.height + adjustedContentInset.bottom - bounds.height
        guard contentOffset.y >= bottom - 10 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now >= nextPageRequestTime else { return }
        nextPageRequestTime = now + 2
        timeline.requestUpdate(direction: .older)
    }

    @objc private func refreshControlValueChanged() {
        let timeline = timeline
        withMainActor(delay: 1) { [weak self] in
            self?.pullToRefresh.endRefreshing()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { [weak timeline] in
            timeline?.requestUpdate(direction: .newer)
        }
    }

    func viewportSnapshot() -> TimelineSource.Viewport? {
        guard !patchResult.context.isEmpty, bounds.width > 0 else { return nil }
        let visibleTop = contentOffset.y + adjustedContentInset.top
        let row = indexPathsForVisibleRows?.first { retainContext(atIndexPath: $0)?.noteId != nil }
        let anchor = row.flatMap { indexPath -> TimelineSource.Viewport.Row? in
            guard indexPath.row > 0, let item = retainContext(atIndexPath: indexPath), let noteId = item.noteId else { return nil }
            // The snapshot has a permanent separator at table row 0, followed by patchResult.context.
            let occurrence = patchResult.context.prefix(indexPath.row - 1).reduce(into: 0) { count, preceding in
                if preceding.noteId == noteId, preceding.kind == item.kind { count += 1 }
            }
            return .init(noteId: noteId, kind: item.kind.rawValue, occurrence: occurrence)
        }
        return .init(
            owner: viewportOwner,
            row: anchor,
            offsetInRow: row.map { Double(visibleTop - rectForRow(at: $0).minY) } ?? 0,
            offsetFromTop: Double(visibleTop),
        )
    }

    func rememberViewport() {
        guard pendingViewport == nil, let viewport = viewportSnapshot() else { return }
        timeline.viewport = viewport
    }

    func setFetchProgress(_ updating: Bool) {
        guard updating != isFetchProgressVisible else { return }
        isFetchProgressVisible = updating
        footerProgressWorkingJobs += updating ? 1 : -1
    }

    func didRender(usingWidth width: CGFloat) {
        renderedWidth = width
        restorePendingViewport()
        if isActive { rememberViewport() }
    }

    private func restorePendingViewport() {
        guard let viewport = pendingViewport, renderedWidth > 0, renderedWidth == bounds.width,
              !patchResult.context.isEmpty else { return }
        pendingViewport = nil
        restoreViewport(viewport)
    }

    func restoreViewport(_ viewport: TimelineSource.Viewport) {
        var offset = CGFloat(viewport.offsetFromTop)
        if let anchor = viewport.row {
            var occurrence = 0
            for (index, item) in patchResult.context.enumerated() where item.noteId == anchor.noteId && item.kind.rawValue == anchor.kind {
                if occurrence == anchor.occurrence {
                    let row = rectForRow(at: IndexPath(row: index + 1, section: 0))
                    offset = row.minY + min(CGFloat(viewport.offsetInRow), row.height)
                    break
                }
                occurrence += 1
            }
        }
        let top = -adjustedContentInset.top
        let bottom = max(top, contentSize.height + adjustedContentInset.bottom - bounds.height)
        let target = CGPoint(x: 0, y: min(max(top, offset + top), bottom))
        if contentOffset != target { setContentOffset(target, animated: false) }
        if isActive { rememberViewport() }
    }
}
