//
//  TimelineFeedView.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/17.
//

import Combine
import SnapKit
import Source
import UIKit

final class TimelineFeedView: UIView, UIScrollViewDelegate {
    weak var source: Source? = Account.shared.source
    var cancellable = Set<AnyCancellable>()
    let renderQueue = DispatchQueue(label: "wiki.qaq.timeline.render")
    let refreshCaller = CurrentValueSubject<Bool, Never>(true)
    @Published var layoutWidth: CGFloat = 0
    @Published var scrollLocation: CGPoint = .zero

    private let legacyTable: LegacyTimelineTableView?
    private let list: TimelineListSurface?
    var usesList: Bool { list != nil }
    var shouldRestoreAfterListApply: Bool { list?.readerOwnsOffset == false }
    let scrollView: UIScrollView
    var visibleRows: [Int] {
        list?.visibleRows ?? legacyTable?.indexPathsForVisibleRows?.map(\.row) ?? []
    }

    func rowRect(at index: Int) -> CGRect {
        list?.rowRect(at: index) ?? legacyTable?.rectForRow(at: IndexPath(row: index, section: 0)) ?? .zero
    }

    var shouldYieldPanToPager: ((UIPanGestureRecognizer) -> Bool)? {
        didSet { legacyTable?.shouldYieldPanToPager = shouldYieldPanToPager }
    }

    let _dataBuildQueue = DispatchQueue(label: "wiki.qaq.note.table.builder")
    let timeline: TimelineSource
    let pullToRefresh = UIRefreshControl()
    private(set) var isActive = false
    private(set) var allowsRowImages = false
    private var canPageDuringScroll = false
    private let viewportOwner = UUID()
    private var pendingViewport: TimelineSource.Viewport?
    private var renderedWidth: CGFloat = 0
    private var isFetchProgressVisible = false
    @Published private(set) var defersPagerUpdates = false
    private var needsRenderAfterPaging = false
    private var prependSettlementTimer: Timer?

    struct PatchResult: Equatable {
        let order: Int
        let context: [NoteCell.Context]
    }

    static let initialPatchOrder = Int.min

    @Published var patchResult: PatchResult = .init(order: initialPatchOrder, context: []) {
        didSet { assert(Thread.isMainThread) }
    }

    private let separator = NoteCell.Context(kind: .separator)
    var context: [NoteCell.Context] { [separator] + patchResult.context }

    var onViewportScroll: ((UIScrollView) -> Void)?
    var guider: NoteTableView.NewItemGuider?

    init(timeline: TimelineSource) {
        self.timeline = timeline
        // Keep the legacy surface available for debug parity checks.
        #if DEBUG
            let useList = ProcessInfo.processInfo.environment["KIMIS_LISTVIEWKIT"] != "0" && !ProcessInfo.processInfo.arguments.contains("-TimelineLegacyTable")
        #else
            let useList = true
        #endif
        if useList {
            let list = TimelineListSurface()
            self.list = list
            legacyTable = nil
            scrollView = list.scrollView
        } else {
            let table = LegacyTimelineTableView()
            legacyTable = table
            list = nil
            scrollView = table
        }
        super.init(frame: .zero)
        addSubview(scrollView)
        scrollView.snp.makeConstraints { $0.edges.equalToSuperview() }
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.alwaysBounceVertical = true
        scrollView.scrollsToTop = false
        scrollView.refreshControl = pullToRefresh
        scrollView.panGestureRecognizer.addTarget(self, action: #selector(trackPagingGesture(_:)))
        pullToRefresh.addTarget(self, action: #selector(refreshControlValueChanged), for: .valueChanged)
        legacyTable?.$scrollLocation
            .sink { [weak self] in self?.scrollLocation = $0 }
            .store(in: &cancellable)
        legacyTable?.progressIndicator.isHidden = true
        list?.scrollView.delegate = self
        list?.onSelect = { [weak self] noteID in
            guard let self else { return }
            source?.timeline.pointOfInterest = noteID
            ControllerRouting.pushing(tag: .note, referencer: scrollView, associatedData: noteID)
        }
        createPublishers()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { prependSettlementTimer?.invalidate() }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        scrollLocation = scrollView.contentOffset
        // Drive the header from the actual UIKit scroll frame, including on Duo.
        // Pagination and viewport persistence stay deferred outside this callback.
        if isActive, window != nil, !defersPagerUpdates { onViewportScroll?(scrollView) }
    }

    override func layoutSubviews() {
        if layoutWidth > 0, layoutWidth != bounds.width, pendingViewport == nil {
            pendingViewport = viewportSnapshot()
        }
        super.layoutSubviews()
        if layoutWidth != bounds.width { layoutWidth = bounds.width }
        refreshImageVisibility()
    }

    func setRowImagesAllowed(_ allowed: Bool) {
        guard allowsRowImages != allowed else { return }
        allowsRowImages = allowed
        refreshImageVisibility()
    }

    private func refreshImageVisibility() {
        list?.refreshImageVisibility()
        if let legacyTable {
            for case let cell as NoteCell in legacyTable.visibleCells { cell.refreshImageVisibility() }
        }
    }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        if !active, timeline.viewport?.owner == viewportOwner || timeline.viewport == nil {
            rememberViewport()
        }
        isActive = active
        canPageDuringScroll = false
        scrollView.scrollsToTop = active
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
        // Both recognizers can begin without a failure dependency. If the
        // pager accepts a horizontal start, stop the simultaneous list pan.
        list?.scrollView.panGestureRecognizer.isEnabled = !deferred
        if deferred { canPageDuringScroll = false }
        if !deferred { list?.setUpdating(isFetchProgressVisible) }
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

    private func readerOwnsOffset(includingLegacy: Bool) -> Bool {
        if let list { return list.readerOwnsOffset }
        return includingLegacy && (scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating)
    }

    func canApplyPrepend(includingLegacy: Bool = false) -> Bool {
        guard canApplyPagerUpdate() else { return false }
        guard !readerOwnsOffset(includingLegacy: includingLegacy) else {
            deferUntilReaderSettles(includingLegacy: includingLegacy)
            return false
        }
        return true
    }

    private func deferUntilReaderSettles(includingLegacy: Bool) {
        // Keep the patch uncommitted; replay from the last order after vertical
        // ownership ends. A touch can interrupt deceleration without a delegate callback.
        if prependSettlementTimer == nil {
            let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] timer in
                guard let self else { timer.invalidate(); return }
                guard !readerOwnsOffset(includingLegacy: includingLegacy) else { return }
                timer.invalidate()
                prependSettlementTimer = nil
                if canApplyPagerUpdate() { refreshCaller.send(true) }
            }
            prependSettlementTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    @objc private func trackPagingGesture(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            canPageDuringScroll = isActive && !defersPagerUpdates
        case .ended:
            if pan.velocity(in: scrollView).y >= 0 { canPageDuringScroll = false }
        case .cancelled, .failed:
            canPageDuringScroll = false
        default:
            break
        }
    }

    func didScrollVertically() {
        guard isActive, window != nil else { return }
        if scrollView.isDragging || scrollView.isDecelerating { pendingViewport = nil }
        if !usesList { onViewportScroll?(scrollView) }
        guard canPageDuringScroll, !defersPagerUpdates, !pullToRefresh.isRefreshing, !timeline.updating,
              scrollView.isDragging || scrollView.isDecelerating else { return }
        if scrollView.isDragging, scrollView.panGestureRecognizer.velocity(in: scrollView).y >= 0 { return }

        // Both surfaces expose their note-row geometry. Measure to the last row,
        // not the footer or bottom bounce, and scale the lead with the viewport.
        let lastRow = patchResult.context.count // row zero is the permanent separator
        let insets = scrollView.adjustedContentInset
        let viewportHeight = scrollView.bounds.height - insets.top - insets.bottom
        guard lastRow > 0, viewportHeight > 0, !visibleRows.isEmpty,
              scrollView.contentOffset.y >= -insets.top else { return }
        let tail = rowRect(at: lastRow)
        let viewportBottom = scrollView.contentOffset.y + scrollView.bounds.height - insets.bottom
        guard tail.maxY > 0, tail.maxY - viewportBottom <= 1.5 * viewportHeight else { return }

        // No timer or completion callback can chain requests while parked at the
        // tail. A new drag is needed even if this page completes during momentum.
        canPageDuringScroll = false
        let order = patchResult.order
        timeline.requestOlderPage(throughPatch: order) { [weak self] in
            guard let self else { return false }
            return isActive && window != nil && !defersPagerUpdates && patchResult.order == order
        }
    }

    func loadOlderFromEmptyFeed() {
        guard isActive, window != nil, !defersPagerUpdates, !pullToRefresh.isRefreshing,
              !timeline.updating, patchResult.context.isEmpty else { return }
        let order = patchResult.order
        timeline.requestOlderPageFromEmptyFeed(throughPatch: order) { [weak self] in
            guard let self else { return false }
            return isActive && window != nil && !defersPagerUpdates && !pullToRefresh.isRefreshing
                && patchResult.order == order && patchResult.context.isEmpty
        }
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

    func viewportSnapshot(excluding removed: Set<UUID> = []) -> TimelineSource.Viewport? {
        guard !patchResult.context.isEmpty, bounds.width > 0 else { return nil }
        let visibleTop = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        let rows = context
        let visible = visibleRows
        func isSurvivingNote(_ index: Int) -> Bool {
            guard let item = rows[safe: index], item.noteId != nil else { return false }
            guard case let .note(anchor) = item.timelineID, let id = anchor.nodePresentationID else { return true }
            return !removed.contains(id)
        }
        let visibleNote = visible.first { index in
            isSurvivingNote(index) && (!usesList || rowRect(at: index).maxY > visibleTop)
        }
        // When a gap is the only visible row, pin to its older neighbor instead
        // of an absolute offset that would point into the incoming page.
        let fallback = visible.first { index in
            rows[safe: index]?.timelineGap != nil || (!removed.isEmpty && rows[safe: index]?.noteId != nil)
        }
        let row = visibleNote ?? fallback.flatMap { index in
            rows.indices.dropFirst(index + 1).first(where: isSurvivingNote)
                ?? rows.indices.prefix(index).last(where: isSurvivingNote)
        }
        let anchor = row.flatMap { index -> TimelineSource.Viewport.Row? in
            guard index > 0, let item = rows[safe: index], let noteId = item.noteId else { return nil }
            if case let .note(anchor) = item.timelineID { return anchor }
            let occurrence = patchResult.context.prefix(index - 1).reduce(into: 0) { count, preceding in
                if preceding.noteId == noteId, preceding.kind == item.kind { count += 1 }
            }
            return .init(noteId: noteId, kind: item.kind.rawValue, occurrence: occurrence)
        }
        return .init(
            owner: viewportOwner,
            row: anchor,
            offsetInRow: row.map { Double(visibleTop - rowRect(at: $0).minY) } ?? 0,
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
        legacyTable?.footerProgressWorkingJobs += updating ? 1 : -1
        if !defersPagerUpdates { list?.setUpdating(updating) }
    }

    func refreshDisplay(_ result: PatchResult) {
        if let legacyTable, patchResult == result {
            legacyTable.updateAndReconfigureVisibleCells()
        } else {
            let previousViewport = shouldRestoreAfterListApply ? viewportSnapshot() : nil
            display(result, replacing: true)
            if let previousViewport { restoreViewport(previousViewport) }
        }
    }

    nonisolated static func preparedResult(_ result: PatchResult, copyingContexts: Bool) -> PatchResult {
        // The list retains committed contexts for virtualization. Lay out a new
        // set on the worker so a skipped/late patch cannot mutate mounted rows.
        guard copyingContexts else { return result }
        return .init(order: result.order, context: result.context.map { item in
            let copy = NoteCell.Context(kind: item.kind, noteId: item.noteId, connectors: item.connectors)
            copy.source = item.source
            copy.timelineID = item.timelineID
            copy.timelineGap = item.timelineGap
            copy.loadTimelineGap = item.loadTimelineGap
            copy.countsTowardTimelineUnread = item.countsTowardTimelineUnread
            copy.disablePaddingAfter = item.disablePaddingAfter
            copy.disableRenoteOptomization = item.disableRenoteOptomization
            copy.disableOperationStrip = item.disableOperationStrip
            copy.disablePreviewReason = item.disablePreviewReason
            return copy
        })
    }

    func display(_ result: PatchResult, replacing: Bool) {
        if let legacyTable {
            let rows = [separator] + result.context
            if replacing {
                legacyTable.context = rows
                legacyTable.reloadData()
            } else {
                legacyTable.applyPatch(rows)
            }
            legacyTable.progressIndicator.isHidden = result.context.isEmpty
        } else {
            list?.apply(rows: [separator] + result.context)
        }
        patchResult = result
    }

    func scrollToTop() {
        if let legacyTable {
            let firstRow = IndexPath(row: 0, section: 0)
            if legacyTable.isExist(indexPath: firstRow) {
                legacyTable.scrollToRow(at: firstRow, at: .top, animated: true)
            }
        } else {
            let top = -scrollView.adjustedContentInset.top
            scrollView.setContentOffset(CGPoint(x: 0, y: top), animated: true)
        }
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
        if let anchor = viewport.row, let index = index(for: anchor) {
            list?.settleRow(at: index + 1)
            let row = rowRect(at: index + 1)
            offset = row.minY + min(CGFloat(viewport.offsetInRow), row.height)
        }
        let top = -scrollView.adjustedContentInset.top
        let bottom = max(top, scrollView.contentSize.height + scrollView.adjustedContentInset.bottom - bounds.height)
        let target = CGPoint(x: 0, y: min(max(top, offset + top), bottom))
        if scrollView.contentOffset != target { scrollView.setContentOffset(target, animated: false) }
        if isActive { rememberViewport() }
    }

    private func index(for anchor: TimelineSource.Viewport.Row) -> Int? {
        anchor.index(in: patchResult.context.map {
            guard case let .note(row) = $0.timelineID else { return nil }
            return row
        })
    }
}
