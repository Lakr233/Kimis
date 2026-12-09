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
    private var pullRefreshID: UUID?
    private var awaitingRefreshPatch: Int?
    private(set) var isActive = false
    private(set) var allowsRowImages = false
    private var canPageDuringScroll = false
    #if targetEnvironment(macCatalyst)
        private var lastScrollOffsetY: CGFloat?
        private var lastNonPanPagedOrder: Int?
        private var isAdjustingOffsetProgrammatically = false
    #endif
    private let viewportOwner = UUID()
    private var pendingViewport: TimelineSource.Viewport?
    private var renderedWidth: CGFloat = 0
    private var renderedContentSizeCategory: UIContentSizeCategory?
    private var isFetchProgressVisible = false
    @Published private(set) var defersPagerUpdates = false
    private var needsRenderAfterPaging = false
    private var prependSettlementTimer: Timer?
    private var gapRows: [(index: Int, gap: TimelineSource.Gap)] = []
    private var gapAttempts: [UUID: Int] = [:]
    private var requestedGapID: UUID?
    private var awaitingGapSplice: Int?
    private var gapCheckScheduled = false
    private static let gapBatchesPerApproach = 3

    struct PatchResult: Equatable {
        let order: Int
        let context: [NoteCell.Context]
    }

    static let initialPatchOrder = Int.min

    @Published var patchResult: PatchResult = .init(order: initialPatchOrder, context: []) {
        didSet { assert(Thread.isMainThread) }
    }

    var context: [NoteCell.Context] { patchResult.context }

    var onViewportScroll: ((UIScrollView) -> Void)?
    var onRenderCommitted: (() -> Void)?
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

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            gapAttempts.removeAll()
            finishPullRefresh()
            #if targetEnvironment(macCatalyst)
                lastScrollOffsetY = nil
            #endif
        }
        scheduleGapCheck()
    }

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
        scheduleGapCheck()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            refreshCaller.send(true)
        }
    }

    func canApplyRender(width: CGFloat, contentSizeCategory: UIContentSizeCategory, allowInitialRender: Bool = false) -> Bool {
        guard canApplyPagerUpdate(allowInitialRender: allowInitialRender), bounds.width == width,
              traitCollection.preferredContentSizeCategory == contentSizeCategory else { return false }
        // Don't fight the reader's scrolling when new typography changes row heights.
        guard let renderedContentSizeCategory else { return true }
        return renderedContentSizeCategory == contentSizeCategory || canApplyPrepend(includingLegacy: true)
    }

    func prepareViewportForFontChange(to category: UIContentSizeCategory, excluding removed: Set<UUID> = []) {
        if let renderedContentSizeCategory, renderedContentSizeCategory != category, pendingViewport == nil {
            pendingViewport = viewportSnapshot(excluding: removed)
        }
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
        scrollView.scrollsToTop = active
        if active {
            prepareStoredViewport()
            #if targetEnvironment(macCatalyst)
                lastScrollOffsetY = scrollView.contentOffset.y
            #endif
        } else {
            canPageDuringScroll = false
            gapAttempts.removeAll()
            finishPullRefresh()
            #if targetEnvironment(macCatalyst)
                lastScrollOffsetY = nil
            #endif
        }
        refreshGapSpinners()
        scheduleGapCheck()
    }

    func prepareStoredViewport() {
        guard let viewport = timeline.viewport, viewport.owner != viewportOwner else { return }
        pendingViewport = viewport
        restorePendingViewport()
    }

    func setHorizontalPagerDragActive(_ active: Bool) {
        // Stop a simultaneous list pan only while the pager owns a drag.
        // Vertical input must still be available when a settle is caught.
        list?.scrollView.panGestureRecognizer.isEnabled = !active
    }

    func setPagerUpdatesDeferred(_ deferred: Bool) {
        guard defersPagerUpdates != deferred else { return }
        defersPagerUpdates = deferred
        if deferred { canPageDuringScroll = false }
        if !deferred {
            list?.setUpdating(isFetchProgressVisible)
            scheduleGapCheck()
        }
        refreshGapSpinners()
        if !deferred, needsRenderAfterPaging {
            needsRenderAfterPaging = false
            refreshCaller.send(true)
        }
    }

    func canApplyPagerUpdate(allowInitialRender: Bool = false) -> Bool {
        guard defersPagerUpdates else { return true }
        // A page revealed by a caught swipe can mount its first rows without
        // letting subsequent patches move content during the transition.
        if allowInitialRender, patchResult.order == Self.initialPatchOrder { return true }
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
            // Record the gesture even on an incoming page. Actual requests
            // still require selection and the end of pager deferral.
            canPageDuringScroll = isActive || defersPagerUpdates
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
        if !gapRows.isEmpty {
            forgetDepartedGaps()
            scheduleGapCheck()
        }
        #if targetEnvironment(macCatalyst)
            let currentOffsetY = scrollView.contentOffset.y
            let previousOffsetY = lastScrollOffsetY
            lastScrollOffsetY = currentOffsetY
            let nonPanDownwardScroll: Bool
            if isAdjustingOffsetProgrammatically {
                nonPanDownwardScroll = false
            } else if let previousOffsetY {
                let deltaY = currentOffsetY - previousOffsetY
                if deltaY < -0.5 { lastNonPanPagedOrder = nil }
                nonPanDownwardScroll = deltaY > 0.5 && lastNonPanPagedOrder != patchResult.order
            } else {
                nonPanDownwardScroll = false
            }
            let panPagingAllowed = canPageDuringScroll
                && (scrollView.isDragging || scrollView.isDecelerating)
                && (!scrollView.isDragging || scrollView.panGestureRecognizer.velocity(in: scrollView).y < 0)
            guard !defersPagerUpdates, !pullToRefresh.isRefreshing, !timeline.updating,
                  panPagingAllowed || nonPanDownwardScroll else { return }
        #else
            guard canPageDuringScroll, !defersPagerUpdates, !pullToRefresh.isRefreshing, !timeline.updating,
                  scrollView.isDragging || scrollView.isDecelerating else { return }
            if scrollView.isDragging, scrollView.panGestureRecognizer.velocity(in: scrollView).y >= 0 { return }
        #endif

        // Both surfaces expose their note-row geometry. Measure to the last row,
        // not the footer or bottom bounce, and scale the lead with the viewport.
        let lastRow = patchResult.context.count - 1
        let insets = scrollView.adjustedContentInset
        let viewportHeight = scrollView.bounds.height - insets.top - insets.bottom
        guard lastRow >= 0, viewportHeight > 0, !visibleRows.isEmpty,
              scrollView.contentOffset.y >= -insets.top else { return }
        let tail = rowRect(at: lastRow)
        let viewportBottom = scrollView.contentOffset.y + scrollView.bounds.height - insets.bottom
        guard tail.maxY > 0, tail.maxY - viewportBottom <= 1.5 * viewportHeight else { return }

        // No timer or completion callback can chain requests while parked at the
        // tail. A new drag is needed even if this page completes during momentum.
        canPageDuringScroll = false
        let order = patchResult.order
        #if targetEnvironment(macCatalyst)
            if !panPagingAllowed { lastNonPanPagedOrder = order }
        #endif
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

    func requestManualRefresh() {
        guard isActive, window != nil, !timeline.updating else { return }
        gapAttempts.removeAll()
        timeline.requestRefresh { _ in }
    }

    @objc private func refreshControlValueChanged() {
        guard isActive, window != nil else { finishPullRefresh(); return }
        guard pullRefreshID == nil else { return }
        gapAttempts.removeAll()
        let id = UUID()
        pullRefreshID = id
        timeline.requestRefresh { [weak self] order in
            // An offscreen request may still update its feed's cache, but it
            // cannot end a later pull after switching tabs or layouts.
            guard let self, pullRefreshID == id else { return }
            if let order, patchResult.order < order {
                awaitingRefreshPatch = order
            } else {
                finishPullRefresh()
            }
        }
    }

    private func finishPullRefresh() {
        pullRefreshID = nil
        awaitingRefreshPatch = nil
        guard pullToRefresh.isRefreshing else { return }
        pullToRefresh.endRefreshing()
        scheduleGapCheck()
    }

    private var gapViewport: CGRect? {
        guard isActive, !defersPagerUpdates, let window,
              window.windowScene?.activationState == .foregroundActive else { return nil }
        var visible = convert(bounds, to: window).intersection(window.bounds)
        var ancestor: UIView? = self
        while let view = ancestor {
            guard !view.isHidden, view.alpha > 0.01 else { return nil }
            if view.clipsToBounds { visible = visible.intersection(view.convert(view.bounds, to: window)) }
            guard !visible.isEmpty else { return nil }
            ancestor = view.superview
        }
        let insets = scrollView.adjustedContentInset
        var viewport = scrollView.bounds
        viewport.origin.y += insets.top
        viewport.size.height -= insets.top + insets.bottom
        return viewport.height > 0 ? viewport : nil
    }

    private func gapDistance(at index: Int, from viewport: CGRect) -> CGFloat {
        let row = rowRect(at: index)
        guard !row.isEmpty else { return .infinity }
        return max(0, row.minY - viewport.maxY, viewport.minY - row.maxY)
    }

    private func forgetDepartedGaps() {
        guard !gapAttempts.isEmpty, let viewport = gapViewport else { return }
        // Hysteresis keeps a bounce at the preload threshold from retrying a failure.
        gapAttempts = gapAttempts.filter { id, _ in
            guard let row = gapRows.first(where: { $0.gap.id == id }) else { return false }
            return gapDistance(at: row.index, from: viewport) <= viewport.height * 0.8
        }
    }

    func scheduleGapCheck() {
        guard !gapCheckScheduled, requestedGapID == nil, !gapRows.isEmpty, gapViewport != nil else { return }
        guard awaitingGapSplice.map({ patchResult.order >= $0 }) ?? true else { return }
        gapCheckScheduled = true
        // Separate budgeted batches, even when an entire page is filtered out.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            gapCheckScheduled = false
            approachGapIfNeeded()
        }
    }

    private func approachGapIfNeeded() {
        guard requestedGapID == nil, let viewport = gapViewport,
              !pullToRefresh.isRefreshing, !timeline.updating else { return }
        guard awaitingGapSplice.map({ patchResult.order >= $0 }) ?? true else { return }
        awaitingGapSplice = nil
        forgetDepartedGaps()
        let candidate = gapRows.compactMap { row -> (UUID, CGFloat)? in
            let attempts = gapAttempts[row.gap.id, default: 0]
            guard row.gap.state != .unavailable, attempts < Self.gapBatchesPerApproach,
                  row.gap.state != .retry || attempts == 0 else { return nil }
            let distance = gapDistance(at: row.index, from: viewport)
            return distance <= viewport.height * 0.5 ? (row.gap.id, distance) : nil
        }.min { $0.1 < $1.1 }
        guard let (id, _) = candidate else { return }
        gapAttempts[id, default: 0] += 1
        requestedGapID = id
        timeline.requestGapFill(id: id) { [weak self] in
            guard let self, let viewport = gapViewport, !pullToRefresh.isRefreshing,
                  let row = gapRows.first(where: { $0.gap.id == id }) else { return false }
            return gapDistance(at: row.index, from: viewport) <= viewport.height * 0.8
        } completion: { [weak self] order in
            guard let self else { return }
            requestedGapID = nil
            awaitingGapSplice = order
            if order == nil, gapAttempts[id] != nil {
                // A stale or superseded hint should not keep polling the same cursor.
                gapAttempts[id] = Self.gapBatchesPerApproach
            }
            scheduleGapCheck()
        }
    }

    func showsGapSpinner(for id: UUID) -> Bool {
        timeline.pendingGapID == id && gapViewport != nil
    }

    func refreshGapSpinners() {
        forEachMountedPresenter { ($0 as? TimelineGapPresenter)?.refreshSpinner() }
    }

    private func forEachMountedPresenter(_ action: (NoteRowPresenter) -> Void) {
        list?.forEachMountedPresenter(action)
        if let legacyTable {
            for case let cell as NoteCell in legacyTable.visibleCells {
                if let presenter = cell.timelinePresenter { action(presenter) }
            }
        }
    }

    func revealGapRows(_ ids: Set<NoteCell.Context.TimelineID>, fromBottom: Bool) {
        guard let viewport = gapViewport, !UIAccessibility.isReduceMotionEnabled else { return }
        scrollView.layoutIfNeeded()
        var mounted: [(presenter: NoteRowPresenter, rect: CGRect)] = []
        forEachMountedPresenter { presenter in
            guard let id = presenter.timelineID, ids.contains(id) else { return }
            let rect = presenter.convert(presenter.bounds, to: scrollView)
            if rect.intersects(viewport) { mounted.append((presenter, rect)) }
        }
        guard let seam = fromBottom ? mounted.map(\.rect.maxY).max() : mounted.map(\.rect.minY).min() else { return }
        for (presenter, rect) in mounted {
            let distance = fromBottom ? seam - rect.maxY : rect.minY - seam
            presenter.revealFromGap(fromBottom: fromBottom, delay: min(0.06, distance / 4000))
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
            guard let item = rows[safe: index], let noteId = item.noteId else { return nil }
            if case let .note(anchor) = item.timelineID { return anchor }
            let occurrence = patchResult.context.prefix(index).reduce(into: 0) { count, preceding in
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
        if !updating { scheduleGapCheck() }
    }

    func refreshDisplay(_ result: PatchResult) {
        if let legacyTable, patchResult == result {
            legacyTable.context = result.context
            legacyTable.updateAndReconfigureVisibleCells()
            patchResult = result
        } else {
            let previousViewport = shouldRestoreAfterListApply && pendingViewport == nil ? viewportSnapshot() : nil
            display(result, replacing: true)
            if let previousViewport { restoreViewport(previousViewport) }
        }
    }

    nonisolated static func preparedResult(_ result: PatchResult) -> PatchResult {
        .init(order: result.order, context: result.context.map { $0.copyForLayout() })
    }

    func display(_ result: PatchResult, replacing: Bool) {
        if let legacyTable {
            let rows = result.context
            if replacing {
                legacyTable.context = rows
                legacyTable.reloadData()
            } else {
                legacyTable.applyPatch(rows)
            }
            legacyTable.progressIndicator.isHidden = result.context.isEmpty
        } else {
            list?.apply(rows: result.context)
        }
        gapRows = result.context.enumerated().compactMap { index, row in
            row.timelineGap.map { (index, $0) }
        }
        patchResult = result
    }

    func scrollToTop() {
        #if targetEnvironment(macCatalyst)
            isAdjustingOffsetProgrammatically = true
            defer {
                isAdjustingOffsetProgrammatically = false
                lastScrollOffsetY = scrollView.contentOffset.y
                lastNonPanPagedOrder = nil
            }
        #endif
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

    func didRender(usingWidth width: CGFloat, contentSizeCategory: UIContentSizeCategory) {
        renderedWidth = width
        renderedContentSizeCategory = contentSizeCategory
        restorePendingViewport()
        if isActive { rememberViewport() }
        // Both list backends have applied the rows and restored the reading
        // anchor here. A deferred render must not dismiss the refresh control.
        if let order = awaitingRefreshPatch, patchResult.order >= order {
            finishPullRefresh()
        }
        scheduleGapCheck()
        onRenderCommitted?()
    }

    var hasLaidOutFirstFrame: Bool {
        guard isActive, !context.isEmpty, renderedWidth > 0, renderedWidth == bounds.width,
              renderedContentSizeCategory == traitCollection.preferredContentSizeCategory else { return false }
        scrollView.layoutIfNeeded()
        let viewport = scrollView.bounds.inset(by: scrollView.adjustedContentInset)
        guard !viewport.isEmpty else { return false }
        var hasVisibleRow = false
        forEachMountedPresenter { presenter in
            guard !hasVisibleRow, presenter.window != nil,
                  presenter.convert(presenter.bounds, to: scrollView).intersects(viewport) else { return }
            switch presenter.timelineID {
            case .note, .gap:
                // A restored viewport can legitimately contain only a gap.
                presenter.layoutIfNeeded()
                hasVisibleRow = !presenter.container.bounds.isEmpty
            case .separator, nil:
                break
            }
        }
        return hasVisibleRow
    }

    private func restorePendingViewport() {
        guard let viewport = pendingViewport, renderedWidth > 0, renderedWidth == bounds.width,
              renderedContentSizeCategory == traitCollection.preferredContentSizeCategory,
              !patchResult.context.isEmpty else { return }
        pendingViewport = nil
        restoreViewport(viewport)
    }

    func restoreViewport(_ viewport: TimelineSource.Viewport) {
        var offset = CGFloat(viewport.offsetFromTop)
        if let anchor = viewport.row, let index = index(for: anchor) {
            list?.settleRow(at: index)
            let row = rowRect(at: index)
            offset = row.minY + min(CGFloat(viewport.offsetInRow), row.height)
        }
        let top = -scrollView.adjustedContentInset.top
        let bottom = max(top, scrollView.contentSize.height + scrollView.adjustedContentInset.bottom - bounds.height)
        let target = CGPoint(x: 0, y: min(max(top, offset + top), bottom))
        if scrollView.contentOffset != target {
            #if targetEnvironment(macCatalyst)
                isAdjustingOffsetProgrammatically = true
                scrollView.setContentOffset(target, animated: false)
                isAdjustingOffsetProgrammatically = false
                lastScrollOffsetY = scrollView.contentOffset.y
            #else
                scrollView.setContentOffset(target, animated: false)
            #endif
        }
        if isActive { rememberViewport() }
    }

    private func index(for anchor: TimelineSource.Viewport.Row) -> Int? {
        anchor.index(in: patchResult.context.map {
            guard case let .note(row) = $0.timelineID else { return nil }
            return row
        })
    }
}
