//
//  TimelineController.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/4/29.
//

import Combine
import SnapKit
import Source
import UIKit
import UIKit.UIGestureRecognizerSubclass

class TimelineController: ViewController {
    private typealias Endpoint = TimelineSource.Endpoint

    private let tabHeader = TimelineHeader()
    #if targetEnvironment(macCatalyst)
        private let tabSafeAreaBackground = MacWindowDragView()
    #else
        private let tabSafeAreaBackground = UIView()
    #endif
    private let tabStrip = TimelineTabStrip()
    private let pager = TimelinePager()
    private let emptyLabel = UILabel()
    private var endpoints: [Endpoint] = []
    private var selectedEndpoint: Endpoint?
    private var pages: [Endpoint: FeedPage] = [:]
    private var laidOutSize: CGSize = .zero
    private var laidOutInsets: UIEdgeInsets = .zero
    private var laidOutDirection: UIUserInterfaceLayoutDirection?
    private var isShowing = false
    private var showsRowImages = false
    private var pagingInProgress = false
    private var drag: PageDrag?
    private var needsEndpointUpdate = false
    private var needsSelectionReveal = false
    private weak var firstFramePage: FeedPage?
    private var firstFrameDeadline: DispatchWorkItem?

    private var headerOffset: CGFloat = 0
    private var previousScrollPosition: CGFloat?
    private var visualEndpoints: [Endpoint] {
        view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? Array(endpoints.reversed()) : endpoints
    }

    private struct PageDrag {
        let startX: CGFloat
        let unresistedStartX: CGFloat
        let startTranslation: CGFloat
        let pendingIndex: Int?
        let range: ClosedRange<Int>
    }

    var extendsFeedToTopEdge: Bool { false }

    init() {
        super.init(nibName: nil, bundle: nil)
        title = NSLocalizedString("Timeline", comment: "Navigation title for the Timeline screen")
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    deinit {
        firstFrameDeadline?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        view.addSubview(pager)
        pager.snp.makeConstraints { make in
            // The feed rows center their contents; the pager must also receive pans in both gutters.
            make.leading.trailing.equalTo(view.safeAreaLayoutGuide)
            make.bottom.equalToSuperview()
            if extendsFeedToTopEdge {
                make.top.equalToSuperview()
            } else {
                make.top.equalTo(view.safeAreaLayoutGuide)
            }
        }

        view.addSubview(tabHeader)
        tabHeader.clipsToBounds = true
        tabHeader.addSubview(tabStrip)
        tabHeader.snp.makeConstraints { make in
            make.top.leading.trailing.equalTo(view.safeAreaLayoutGuide)
        }
        #if targetEnvironment(macCatalyst)
            tabHeader.backgroundColor = tabStrip.backgroundColor
            tabStrip.snp.makeConstraints { make in
                make.top.bottom.centerX.equalToSuperview()
                make.width.lessThanOrEqualTo(IH.contentMaxWidth)
                make.width.lessThanOrEqualToSuperview()
                make.width.equalTo(IH.contentMaxWidth).priority(.high)
            }
        #else
            tabStrip.snp.makeConstraints { make in make.edges.equalToSuperview() }
        #endif
        tabStrip.onSelect = { [weak self] endpoint in self?.select(endpoint, animated: true, userInitiated: true) }

        if extendsFeedToTopEdge {
            // Continue the visible tab chrome above the safe-area-pinned controls without intercepting touches.
            tabSafeAreaBackground.backgroundColor = tabStrip.backgroundColor
            #if targetEnvironment(macCatalyst)
                tabSafeAreaBackground.isUserInteractionEnabled = true
            #else
                tabSafeAreaBackground.isUserInteractionEnabled = false
            #endif
            view.insertSubview(tabSafeAreaBackground, belowSubview: tabHeader)
            tabSafeAreaBackground.snp.makeConstraints { make in
                make.top.equalTo(pager.snp.top)
                make.leading.trailing.equalTo(tabHeader)
                make.bottom.equalTo(tabHeader.snp.top)
            }
        }

        pager.onPan = { [weak self] pan in self?.handlePagerPan(pan) }
        #if targetEnvironment(macCatalyst)
            pager.panGestureRecognizer.isEnabled = false
        #endif
        pager.enclosingNavigationController = { [weak self] in self?.navigationController }
        pager.onWindowChanged = { [weak self] attached in
            self?.setShowing(attached)
            if attached { self?.updateFirstFrameCover() }
        }
        pager.onAccessibilityPage = { [weak self] step in
            guard let self, let selectedEndpoint,
                  let index = visualEndpoints.firstIndex(of: selectedEndpoint),
                  let next = visualEndpoints[safe: index + step] else { return false }
            select(next, animated: false, userInitiated: true)
            UIAccessibility.post(notification: .pageScrolled, argument: next.timelineTabTitle)
            return true
        }

        let separator = UIView()
        separator.backgroundColor = .separator
        separator.isUserInteractionEnabled = false
        #if targetEnvironment(macCatalyst)
            tabHeader.addSubview(separator)
            separator.snp.makeConstraints { make in
                make.leading.trailing.bottom.equalToSuperview()
                make.height.equalTo(1 / max(traitCollection.displayScale, 1))
            }
        #else
            tabStrip.addSubview(separator)
            separator.snp.makeConstraints { make in
                make.leading.trailing.equalTo(tabStrip.frameLayoutGuide)
                make.bottom.equalTo(tabStrip.frameLayoutGuide)
                make.height.equalTo(1 / max(traitCollection.displayScale, 1))
            }
        #endif

        emptyLabel.text = NSLocalizedString("No data", comment: "Empty timeline state")
        emptyLabel.font = .preferredFont(forTextStyle: .body)
        emptyLabel.adjustsFontForContentSizeCategory = true
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.numberOfLines = 0
        emptyLabel.textAlignment = .center
        view.addSubview(emptyLabel)
        emptyLabel.snp.makeConstraints { make in
            make.center.equalTo(pager)
            make.leading.greaterThanOrEqualTo(pager).offset(12)
            make.trailing.lessThanOrEqualTo(pager).offset(-12)
        }
        emptyLabel.isHidden = true

        updateEndpoints()
        source?.$instance
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateEndpoints() }
            .store(in: &cancellable)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        setShowing(true)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        setShowing(false)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        setShowingRowImages(true)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        setShowingRowImages(false)
    }

    private func setShowingRowImages(_ showing: Bool) {
        showsRowImages = showing
        for page in pages.values { page.table.setRowImagesAllowed(showing && !page.isHidden) }
    }

    private func setShowing(_ showing: Bool) {
        guard isShowing != showing else { return }
        isShowing = showing
        if showing {
            updateEndpoints()
        } else {
            endFirstFrameCover()
            updatePageActivity()
            if pagingInProgress {
                endPaging(cancelGesture: true)
                positionPager(animated: false)
            }
        }
    }

    private func updateFirstFrameCover() {
        guard isShowing, let scene = pager.window?.windowScene?.delegate as? SceneDelegate else { return }
        let page = selectedEndpoint.flatMap { pages[$0] }
        if firstFrameDeadline == nil {
            // A temporarily unavailable selection must not use the scene's one shot.
            guard page != nil, scene.takeTimelineFirstFrameCover() else { return }
            let deadline = DispatchWorkItem { [weak self] in self?.endFirstFrameCover() }
            firstFrameDeadline = deadline
            // Automatic capability fallback can move the cover, but never restart this clock.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: deadline)
        }
        guard page !== firstFramePage else { return }
        firstFramePage?.endFirstFrameCover()
        firstFramePage = page
        page?.beginFirstFrameCover { [weak self, weak page] in
            guard let self, let page, firstFramePage === page else { return }
            endFirstFrameCover()
        }
    }

    private func endFirstFrameCover() {
        firstFrameDeadline?.cancel()
        firstFrameDeadline = nil
        firstFramePage?.endFirstFrameCover()
        firstFramePage = nil
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = pager.bounds.size
        let direction = view.effectiveUserInterfaceLayoutDirection
        let insets = pageInsets
        let hasChanged = laidOutSize != size || laidOutDirection != direction
        if pagingInProgress {
            // A drag/settle uses the geometry it began with. Never interpret
            // that offset in a different width or visual endpoint order.
            guard hasChanged else { return }
            endPaging(cancelGesture: true)
            if needsEndpointUpdate { updateEndpoints() }
        }
        if hasChanged || laidOutInsets != insets { layoutPages() }
        applyHeaderOffset()
        if hasChanged { positionPager(animated: false) }
        if hasChanged || needsSelectionReveal {
            needsSelectionReveal = false
            tabStrip.revealSelection(selectedEndpoint, animated: false)
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            // Also reveal the selected button if the tab strip starts overflowing.
            needsSelectionReveal = true
            viewIfLoaded?.setNeedsLayout()
        }
    }

    private func updateEndpoints() {
        guard !pagingInProgress else {
            needsEndpointUpdate = true
            return
        }
        needsEndpointUpdate = false
        let available = source?.availableTimelineEndpoints ?? []
        if available != endpoints {
            endpoints = available
            tabStrip.setEndpoints(endpoints)
            #if targetEnvironment(macCatalyst)
                // On desktop, switching feeds uses tab clicks and keyboard shortcuts rather than mouse-drag paging.
                pager.panGestureRecognizer.isEnabled = false
            #else
                pager.panGestureRecognizer.isEnabled = endpoints.count > 1
            #endif
            layoutPages()
            // A retained selection can have a new index even when size and direction are unchanged.
            positionPager(animated: false)
        }
        emptyLabel.isHidden = !endpoints.isEmpty
        select(source?.timelineEndpoint, animated: false)
    }

    private func select(_ endpoint: Endpoint?, animated: Bool, userInitiated: Bool = false) {
        if let endpoint, !endpoints.contains(endpoint) { return }
        let interruptedPaging = pagingInProgress
        if interruptedPaging { endPaging(cancelGesture: true) }
        let changed = selectedEndpoint != endpoint
        if changed { previousScrollPosition = nil }
        selectedEndpoint = endpoint
        let table = endpoint.flatMap { preparePage(for: $0)?.table }
        updatePageActivity()
        if changed, userInitiated {
            // A user-driven switch is never a new first frame, even if the
            // window became available just before this interaction.
            if table != nil, let scene = pager.window?.windowScene?.delegate as? SceneDelegate {
                _ = scene.takeTimelineFirstFrameCover()
            }
            endFirstFrameCover()
        } else {
            updateFirstFrameCover()
        }
        if changed, let table { updateHeader(for: table.scrollView) }
        if changed {
            tabStrip.updateSelection(endpoint, animated: animated)
            positionPager(animated: animated && !UIAccessibility.isReduceMotionEnabled)
        } else {
            // The strip can have new buttons even when the selected endpoint stays the same.
            tabStrip.updateSelection(endpoint, animated: false)
        }
        if interruptedPaging, !changed { positionPager(animated: false) }
        if isShowing, let endpoint, let source {
            source.selectTimeline(endpoint)
            // If a server capability changed during the swipe, stage the new neighbors after reconciliation.
            if source.availableTimelineEndpoints == endpoints { prepareNeighbors(of: endpoint) }
        }
        if interruptedPaging, needsEndpointUpdate { updateEndpoints() }
    }

    private func prepareNeighbors(of endpoint: Endpoint) {
        let order = visualEndpoints
        guard let index = order.firstIndex(of: endpoint) else { return }
        for neighborIndex in [index - 1, index + 1] {
            guard let neighbor = order[safe: neighborIndex], let page = preparePage(for: neighbor) else { continue }
            page.table.prepareStoredViewport()
            page.table.timeline.requestWarmupIfNeeded()
        }
    }

    private func updatePageActivity() {
        for (endpoint, page) in pages {
            let isSelected = isShowing && endpoint == selectedEndpoint && endpoints.contains(endpoint)
            page.accessibilityElementsHidden = !isSelected
            page.table.setActive(isSelected)
        }
    }

    func scrollSelectedFeedToTop() {
        guard let selectedEndpoint, let table = pages[selectedEndpoint]?.table else { return }
        revealHeader()
        let scrollView = table.scrollView
        scrollView.setContentOffset(CGPoint(x: 0, y: -scrollView.adjustedContentInset.top), animated: true)
    }

    var canStepEndpoint: Bool {
        visualEndpoints.count > 1
    }

    func selectRelativeEndpoint(delta: Int) {
        let order = visualEndpoints
        guard order.count > 1,
              let selectedEndpoint,
              let currentIndex = order.firstIndex(of: selectedEndpoint)
        else { return }
        let nextIndex = (currentIndex + delta + order.count) % order.count
        select(order[nextIndex], animated: true, userInitiated: true)
    }

    func refreshSelectedFeed() {
        guard let selectedEndpoint, let table = pages[selectedEndpoint]?.table else { return }
        table.requestManualRefresh()
    }

    private func preparePage(for endpoint: Endpoint) -> FeedPage? {
        if let page = pages[endpoint] { return page }
        guard let source else { return nil }
        let page = FeedPage(timeline: source.timeline(for: endpoint))
        page.table.onViewportScroll = { [weak self] table in
            guard let self, selectedEndpoint == endpoint else { return }
            updateHeader(for: table)
        }
        page.accessibilityElementsHidden = true
        // Both scroll views decide direction independently at recognition time.
        // A vertical drag must not wait for its enclosing horizontal pager to fail.
        page.table.shouldYieldPanToPager = { [weak pager] pan in pager?.acceptsHorizontalPan(pan) == true }
        pages[endpoint] = page
        pager.addPage(page)
        page.table.setRowImagesAllowed(showsRowImages)
        if let index = visualEndpoints.firstIndex(of: endpoint) {
            layoutPage(page, at: index, size: pager.bounds.size, insets: pageInsets)
        }
        page.table.setPagerUpdatesDeferred(pagingInProgress)
        page.table.setHorizontalPagerDragActive(drag != nil)
        return page
    }

    private var pageInsets: UIEdgeInsets {
        // Leave room for the safe-area-pinned tabs at rest without clipping the scrolling feed there.
        UIEdgeInsets(top: max(0, tabHeader.frame.maxY - pager.frame.minY), left: 0, bottom: view.safeAreaInsets.bottom, right: 0)
    }

    private func layoutPages() {
        let size = pager.bounds.size
        let order = visualEndpoints
        let insets = pageInsets
        laidOutSize = size
        laidOutDirection = view.effectiveUserInterfaceLayoutDirection
        laidOutInsets = insets
        pager.layoutTrack(pageCount: order.count)
        for (endpoint, page) in pages {
            guard let index = order.firstIndex(of: endpoint) else {
                page.isHidden = true
                page.table.setRowImagesAllowed(false)
                continue
            }
            page.isHidden = false
            layoutPage(page, at: index, size: size, insets: insets)
            page.table.setRowImagesAllowed(showsRowImages)
        }
    }

    private func layoutPage(_ page: FeedPage, at index: Int, size: CGSize, insets: UIEdgeInsets) {
        let frame = CGRect(x: CGFloat(index) * size.width, y: 0, width: size.width, height: size.height)
        if page.frame != frame { page.frame = frame }
        page.updateInsets(top: insets.top, bottom: insets.bottom)
        // Give offscreen tables their real width now so they can build rows before a drag.
        if size.width > 0 { page.layoutIfNeeded() }
    }

    private func updateHeader(for table: UIScrollView) {
        #if targetEnvironment(macCatalyst)
            return
        #else
            let top = -table.adjustedContentInset.top
            let bottom = max(top, table.contentSize.height + table.adjustedContentInset.bottom - table.bounds.height)
            let position = min(max(top, table.contentOffset.y), bottom) - top
            defer { previousScrollPosition = position }
            if position <= 0.5 {
                revealHeader()
                return
            }
            guard table.isDragging || table.isDecelerating, let previousScrollPosition else { return }
            // Move the overlay, not the table or its inset, so the row under the finger stays put.
            headerOffset = min(tabHeader.bounds.height, position, max(0, headerOffset + position - previousScrollPosition))
            applyHeaderOffset()
        #endif
    }

    private func revealHeader() {
        headerOffset = 0
        applyHeaderOffset()
    }

    private func applyHeaderOffset() {
        headerOffset = min(headerOffset, tabHeader.bounds.height)
        let transform = CGAffineTransform(translationX: 0, y: -headerOffset)
        if tabStrip.transform != transform { tabStrip.transform = transform }
        let hidden = tabHeader.bounds.height > 0 && headerOffset >= tabHeader.bounds.height
        if tabSafeAreaBackground.isHidden != hidden { tabSafeAreaBackground.isHidden = hidden }
        if tabHeader.accessibilityElementsHidden != hidden { tabHeader.accessibilityElementsHidden = hidden }
        if tabHeader.isUserInteractionEnabled == hidden { tabHeader.isUserInteractionEnabled = !hidden }
    }

    private func positionPager(animated: Bool) {
        guard let selectedEndpoint, let index = visualEndpoints.firstIndex(of: selectedEndpoint) else {
            pager.offsetX = 0
            return
        }
        let x = CGFloat(index) * pager.bounds.width
        // Adjacent taps slide; a distant tap jumps directly rather than passing through unvisited feeds.
        if animated, abs(pager.offsetX - x) <= pager.bounds.width {
            settlePager(at: index)
        } else {
            pager.offsetX = x
        }
    }

    private func handlePagerPan(_ pan: UIPanGestureRecognizer) {
        let width = laidOutSize.width
        let translation = pan.translation(in: pager.superview).x
        switch pan.state {
        case .began:
            guard width > 0, endpoints.count > 1 else { return }
            let pending = pager.stopSettlement()
            let start = pager.offsetX / width
            // From rest, allow one page either way. From a caught settle, include
            // the visible pages and one more in each direction, so the prior
            // destination isn't a wall and reversing can retrace the same path.
            let nearest = Int(start.rounded())
            let lower = pending.map { min(Int(floor(start)), $0) } ?? nearest
            let upper = pending.map { max(Int(ceil(start)), $0) } ?? nearest
            let range = max(0, lower - 1) ... min(endpoints.count - 1, upper + 1)
            let order = visualEndpoints
            for index in range where pages[order[index]] == nil {
                guard let page = preparePage(for: order[index]) else { continue }
                page.table.prepareStoredViewport()
                page.table.timeline.requestWarmupIfNeeded()
            }
            drag = PageDrag(
                startX: pager.offsetX,
                unresistedStartX: pager.unresistedOffsetX,
                startTranslation: translation,
                pendingIndex: pending,
                range: range
            )
            beginPaging()
            for page in pages.values { page.table.setHorizontalPagerDragActive(true) }
        case .changed, .ended:
            guard let drag, width > 0 else { return }
            let distance = drag.startTranslation - translation
            let rawOffset = drag.unresistedStartX + distance
            pager.offsetX = pager.dragOffset(for: rawOffset, in: drag.range)
            guard pan.state == .ended else { return }

            let velocity = -pan.velocity(in: pager.superview).x
            let position = pager.clampedOffsetX / width
            let projection = min(0.45, max(-0.45, velocity * 0.18 / width))
            var destination = Int((position + projection).rounded())
            if abs(velocity) > 500, abs(distance) > 12, (velocity > 0) == (distance > 0) {
                let step = velocity > 0 ? 1 : -1
                let start = drag.startX / width
                // A committed flick in the direction of a caught destination
                // advances past it. A reverse flick targets the other side of
                // the visible seam, not a page relative to the old destination.
                let index: Int
                if let pending = drag.pendingIndex, (CGFloat(pending) - start) * CGFloat(step) > 0 {
                    index = pending + step
                } else if drag.pendingIndex != nil {
                    index = Int(step > 0 ? ceil(start) : floor(start))
                } else {
                    index = Int(start.rounded()) + step
                }
                destination = step > 0 ? max(destination, index) : min(destination, index)
            }
            endPagerDrag()
            settlePager(
                at: min(drag.range.upperBound, max(drag.range.lowerBound, destination)),
                releaseVelocity: pager.dragVelocity(velocity, at: rawOffset, in: drag.range)
            )
        case .cancelled, .failed:
            guard drag != nil else { return }
            endPagerDrag()
            let index = selectedEndpoint.flatMap { visualEndpoints.firstIndex(of: $0) } ?? 0
            settlePager(at: index)
        default:
            break
        }
    }

    private func beginPaging() {
        guard !pagingInProgress else { return }
        pagingInProgress = true
        for page in pages.values { page.table.setPagerUpdatesDeferred(true) }
    }

    private func endPagerDrag() {
        guard drag != nil else { return }
        drag = nil
        for page in pages.values { page.table.setHorizontalPagerDragActive(false) }
    }

    private func endPaging(cancelGesture: Bool = false) {
        pager.stopSettlement()
        endPagerDrag()
        pagingInProgress = false
        if cancelGesture {
            pager.cancelTouches()
            pager.offsetX = pager.clampedOffsetX
        }
        for page in pages.values { page.table.setPagerUpdatesDeferred(false) }
        view.setNeedsLayout()
    }

    private func settlePager(at index: Int, releaseVelocity: CGFloat = 0) {
        guard let endpoint = visualEndpoints[safe: index] else {
            endPaging()
            if needsEndpointUpdate { updateEndpoints() }
            return
        }
        beginPaging()
        pager.settle(at: index, releaseVelocity: releaseVelocity, animated: !UIAccessibility.isReduceMotionEnabled) { [weak self] in
            guard let self else { return }
            endPaging()
            if endpoint != selectedEndpoint, source?.availableTimelineEndpoints.contains(endpoint) == true {
                select(endpoint, animated: false, userInitiated: true)
            } else {
                positionPager(animated: false)
                if let selectedEndpoint, let table = pages[selectedEndpoint]?.table {
                    updateHeader(for: table.scrollView)
                }
            }
            if needsEndpointUpdate { updateEndpoints() }
        }
    }
}

private final class TimelineHeader: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        #if targetEnvironment(macCatalyst)
            return super.hitTest(point, with: event)
        #else
            guard let hit = super.hitTest(point, with: event), hit !== self else { return nil }
            return hit
        #endif
    }

    #if targetEnvironment(macCatalyst)
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            performMacCatalystWindowDrag()
            super.touchesBegan(touches, with: event)
        }
    #endif
}

private final class FeedPage: UIView {
    let table: TimelineFeedView
    private let guider = NoteTableView.NewItemGuider()
    private let feedStatus: TimelineFeedStatusView
    private var onFirstFrameReady: (() -> Void)?
    private var checksFirstFrame = false

    init(timeline: TimelineSource) {
        let table = TimelineFeedView(timeline: timeline)
        self.table = table
        feedStatus = TimelineFeedStatusView(table: table)
        super.init(frame: .zero)
        clipsToBounds = true
        addSubview(table)
        table.snp.makeConstraints { make in make.edges.equalToSuperview() }
        table.guider = guider
        addSubview(guider)
        addSubview(feedStatus)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func beginFirstFrameCover(onReady: @escaping () -> Void) {
        onFirstFrameReady = onReady
        feedStatus.setFirstFrameCovered(true)
        table.accessibilityElementsHidden = true
        table.onRenderCommitted = { [weak self] in self?.checkFirstFrameSoon() }
        feedStatus.onTerminalStatus = { [weak self] in self?.checkFirstFrameSoon() }
        checkFirstFrameSoon()
    }

    func endFirstFrameCover() {
        guard onFirstFrameReady != nil else { return }
        onFirstFrameReady = nil
        table.onRenderCommitted = nil
        feedStatus.onTerminalStatus = nil
        table.accessibilityElementsHidden = false
        feedStatus.setFirstFrameCovered(false)
    }

    private func checkFirstFrameSoon() {
        guard onFirstFrameReady != nil, !checksFirstFrame else { return }
        checksFirstFrame = true
        // Let the patch, anchor restoration, and status publisher all commit
        // before inspecting what is actually mounted in the viewport.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            checksFirstFrame = false
            guard let onFirstFrameReady, window != nil, !feedStatus.bounds.isEmpty else { return }
            if feedStatus.hasTerminalStatus || table.hasLaidOutFirstFrame {
                onFirstFrameReady()
            }
        }
    }

    func updateInsets(top: CGFloat, bottom: CGFloat) {
        let table = self.table.scrollView
        guard table.contentInset.top != top || table.contentInset.bottom != bottom else { return }
        let y = table.contentOffset.y
        let oldTop = -table.adjustedContentInset.top
        let oldBottom = max(oldTop, table.contentSize.height + table.adjustedContentInset.bottom - table.bounds.height)
        let wasAtTop = y <= oldTop + 0.5
        let wasAtBottom = y >= oldBottom - 0.5
        table.contentInset = UIEdgeInsets(top: top, left: 0, bottom: bottom, right: 0)
        table.verticalScrollIndicatorInsets = table.contentInset
        setNeedsLayout()
        let newTop = -table.adjustedContentInset.top
        let newBottom = max(newTop, table.contentSize.height + table.adjustedContentInset.bottom - table.bounds.height)
        let newY = wasAtTop ? newTop : (wasAtBottom ? newBottom : min(max(newTop, y), newBottom))
        table.setContentOffset(CGPoint(x: 0, y: newY), animated: false)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let table = self.table.scrollView
        let inset = IH.preferredPadding(usingWidth: bounds.width)
        let top = table.contentInset.top
        let height = max(0, bounds.height - top - table.contentInset.bottom)
        feedStatus.frame = CGRect(x: 0, y: top, width: bounds.width, height: height)
        checkFirstFrameSoon()
        let size = guider.intrinsicContentSize
        #if targetEnvironment(macCatalyst)
            let columnWidth = IH.containerWidth(usingWidth: bounds.width)
            let columnRight = (bounds.width + columnWidth) / 2
            let guiderInset = IH.preferredPadding(usingWidth: columnWidth)
            guider.frame = CGRect(x: columnRight - size.width - guiderInset, y: table.contentInset.top + guiderInset, width: size.width, height: size.height)
        #else
            guider.frame = CGRect(x: bounds.width - size.width - inset, y: table.contentInset.top + inset, width: size.width, height: size.height)
        #endif
    }
}

/// Keeps the feed frames fixed on a translating track inside a stationary viewport.
final class TimelinePager: UIView, UIGestureRecognizerDelegate {
    private struct Settlement {
        let index: Int
        let completion: () -> Void
    }

    private struct Motion {
        let animator: UIViewPropertyAnimator
        let startX: CGFloat
    }

    private let track = UIView()
    private var settlement: Settlement?
    private var motion: Motion?
    private let catchGesture = UILongPressGestureRecognizer()
    let panGestureRecognizer = UIPanGestureRecognizer()
    private var pageCount = 0

    private var lastOffsetX: CGFloat { CGFloat(max(0, pageCount - 1)) * bounds.width }
    private var edgeLimit: CGFloat { min(16, bounds.width * 0.04) }
    private let edgeGain: CGFloat = 0.35
    private var allowsEdgeResistance: Bool { !UIAccessibility.isReduceMotionEnabled && edgeLimit > 0 }
    var clampedOffsetX: CGFloat { min(lastOffsetX, max(0, offsetX)) }

    var offsetX: CGFloat {
        get { -track.transform.tx }
        set {
            guard newValue != offsetX else { return }
            UIView.performWithoutAnimation {
                track.transform = CGAffineTransform(translationX: -newValue, y: 0)
            }
        }
    }

    private var displayedOffsetX: CGFloat {
        guard let motion else { return offsetX }
        // The model already holds the destination. Before there is a presentation
        // layer, the last known displayed position is the animation's start.
        return track.layer.presentation().map { -$0.affineTransform().tx } ?? motion.startX
    }

    var unresistedOffsetX: CGFloat {
        let edge = offsetX - clampedOffsetX
        guard edge != 0, abs(edge) < edgeLimit else { return offsetX }
        // Undo the rubber band at the sampled offset so catching an edge
        // return and starting a new drag doesn't apply the resistance twice.
        return clampedOffsetX + edge / (edgeGain * (1 - abs(edge) / edgeLimit))
    }

    func dragOffset(for rawOffset: CGFloat, in range: ClosedRange<Int>) -> CGFloat {
        let lower = CGFloat(range.lowerBound) * bounds.width
        let upper = CGFloat(range.upperBound) * bounds.width
        let bounded = min(upper, max(lower, rawOffset))
        let edge = rawOffset - bounded
        guard allowsEdgeResistance, (edge < 0 && bounded == 0) || (edge > 0 && bounded == lastOffsetX) else {
            return bounded
        }
        // Reveal only a small amount of the normal Timeline canvas at a real
        // outer edge. Internal page seams remain flush and frames never change.
        return bounded + edgeGain * edge / (1 + edgeGain * abs(edge) / edgeLimit)
    }

    func dragVelocity(_ velocity: CGFloat, at rawOffset: CGFloat, in range: ClosedRange<Int>) -> CGFloat {
        let lower = CGFloat(range.lowerBound) * bounds.width
        let upper = CGFloat(range.upperBound) * bounds.width
        let bounded = min(upper, max(lower, rawOffset))
        let edge = offsetX - clampedOffsetX
        if edge != 0, allowsEdgeResistance {
            // The derivative of the rubber band gives the displayed velocity.
            let remaining = 1 - abs(edge) / edgeLimit
            return velocity * edgeGain * remaining * remaining
        }
        if rawOffset != bounded || (rawOffset == lower && velocity < 0) || (rawOffset == upper && velocity > 0) {
            return 0
        }
        return velocity
    }

    func addPage(_ page: UIView) { track.addSubview(page) }

    func layoutTrack(pageCount: Int) {
        self.pageCount = pageCount
        let size = CGSize(width: CGFloat(pageCount) * bounds.width, height: bounds.height)
        track.bounds = CGRect(origin: .zero, size: size)
        track.center = CGPoint(x: size.width / 2, y: size.height / 2)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // System-edge touches do not run the catcher. Keep their normal UIKit
        // routing rather than pairing a presentation hit with model coordinates.
        guard motion != nil, isOutsideSystemEdges(convert(point, to: window)) else {
            return super.hitTest(point, with: event)
        }
        // The catcher will freeze the track for the touched feed/gallery, not
        // the one under the animator's model destination.
        guard isUserInteractionEnabled, !isHidden, alpha > 0.01, self.point(inside: point, with: event) else { return nil }
        let trackPoint = CGPoint(x: point.x + displayedOffsetX, y: point.y)
        return track.hitTest(trackPoint, with: event) ?? self
    }

    var isMoving: Bool {
        settlement != nil || panGestureRecognizer.state == .began || panGestureRecognizer.state == .changed
    }

    var onPan: ((UIPanGestureRecognizer) -> Void)?
    var onAccessibilityPage: ((Int) -> Bool)?
    var onWindowChanged: ((Bool) -> Void)?
    var enclosingNavigationController: (() -> UINavigationController?)?

    init() {
        super.init(frame: .zero)
        clipsToBounds = true
        // Match the page canvas when a resisted outer-edge pull reveals it.
        backgroundColor = .platformBackground
        addSubview(track)
        NotificationCenter.default.addObserver(
            self, selector: #selector(reduceMotionChanged),
            name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil
        )

        panGestureRecognizer.maximumNumberOfTouches = 1
        panGestureRecognizer.delegate = self
        panGestureRecognizer.addTarget(self, action: #selector(handlePan(_:)))
        addGestureRecognizer(panGestureRecognizer)

        // Capture a moving page on touch-down, but never compete with normal
        // taps at rest. Other pans (vertical feeds, galleries) may still begin.
        catchGesture.minimumPressDuration = 0
        catchGesture.allowableMovement = .greatestFiniteMagnitude
        // Hold the hit view's touchesBegan until the zero-delay catcher decides.
        // Only .began freezes motion; a hit test alone can never stop the spring.
        catchGesture.delaysTouchesBegan = true
        catchGesture.delaysTouchesEnded = false
        catchGesture.delegate = self
        catchGesture.addTarget(self, action: #selector(handleCatch(_:)))
        addGestureRecognizer(catchGesture)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onWindowChanged?(window != nil)
    }

    func settle(at index: Int, releaseVelocity: CGFloat, animated: Bool, completion: @escaping () -> Void) {
        stopSettlement()
        settlement = Settlement(index: index, completion: completion)
        if animated {
            resumeSettlement(velocity: releaseVelocity)
        } else {
            finishSettlement()
        }
    }

    @discardableResult
    func stopSettlement() -> Int? {
        let index = settlement?.index
        settlement = nil
        freezeMotion()
        return index
    }

    func cancelTouches() {
        if panGestureRecognizer.isEnabled {
            panGestureRecognizer.isEnabled = false
            panGestureRecognizer.isEnabled = true
        }
        catchGesture.isEnabled = false
        catchGesture.isEnabled = true
    }

    private func freezeMotion() {
        guard let motion else { return }
        let displayedX = displayedOffsetX
        // Invalidate the animator before it can deliver a completion. Stop
        // and replace the model destination together, without animating the catch.
        self.motion = nil
        UIView.performWithoutAnimation {
            motion.animator.stopAnimation(true)
            track.transform = CGAffineTransform(translationX: -displayedX, y: 0)
        }
    }

    private func resumeSettlement(velocity: CGFloat = 0) {
        guard let settlement, motion == nil else { return }
        let width = bounds.width
        let startX = offsetX
        let targetX = CGFloat(settlement.index) * width
        let delta = targetX - startX
        guard !UIAccessibility.isReduceMotionEnabled, window != nil, width > 0, abs(delta) > 0.5 else {
            finishSettlement()
            return
        }

        let returningFromEdge = (startX < 0 && targetX == 0) || (startX > lastOffsetX && targetX == lastOffsetX)
        let duration = returningFromEdge ? 0.22 : min(0.34, max(0.13, Double(abs(delta) / width) * 0.30))
        // UIKit expects velocity relative to the signed change in the animated
        // property. Offset and track translation both invert, so velocity/delta
        // is positive toward the target and negative when moving away from it.
        // Critical damping and conservative velocity caps keep the spring from
        // reaching past the destination or retreating past the adjacent page.
        let direction: CGFloat = delta < 0 ? -1 : 1
        let adjacentX = min(lastOffsetX, max(0, targetX - direction * width))
        let awayRoom = returningFromEdge
            ? max(0, edgeLimit - abs(delta))
            : min(width * 0.05, max(0, (startX - adjacentX) * direction))
        let time = CGFloat(duration)
        let relativeVelocity = min(1 / time, max(-awayRoom / (time * abs(delta)), velocity / delta))
        let timing = UISpringTimingParameters(dampingRatio: 1, initialVelocity: CGVector(dx: relativeVelocity, dy: 0))
        let animator = UIViewPropertyAnimator(duration: duration, timingParameters: timing)
        animator.isUserInteractionEnabled = true
        motion = Motion(animator: animator, startX: startX)
        animator.addAnimations { [track] in
            track.transform = CGAffineTransform(translationX: -targetX, y: 0)
        }
        animator.addCompletion { [weak self, weak animator] position in
            guard let self, let animator, motion?.animator === animator, position == .end else { return }
            motion = nil
            finishSettlement()
        }
        animator.startAnimation()
    }

    private func finishSettlement() {
        guard let settlement else { return }
        stopSettlement()
        offsetX = CGFloat(settlement.index) * bounds.width
        settlement.completion()
    }

    @objc private func reduceMotionChanged() {
        if UIAccessibility.isReduceMotionEnabled { finishSettlement() }
    }

    @objc private func handlePan(_ pan: UIPanGestureRecognizer) { onPan?(pan) }

    @objc private func handleCatch(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began: freezeMotion()
        case .ended, .cancelled: resumeSettlement()
        default: break
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer === catchGesture else { return true }
        return motion != nil && isOutsideSystemEdges(touch.location(in: window))
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panGestureRecognizer else {
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
        return acceptsHorizontalPan(panGestureRecognizer) && super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panGestureRecognizer,
              let nav = enclosingNavigationController?(),
              nav.viewControllers.count > 1
        else { return false }
        if other === nav.interactivePopGestureRecognizer { return true }
        if #available(iOS 26.0, *), other === nav.interactiveContentPopGestureRecognizer { return true }
        return false
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === catchGesture || other === catchGesture {
            let peer = gestureRecognizer === catchGesture ? other : gestureRecognizer
            return peer is UIPanGestureRecognizer || peer is UISwipeGestureRecognizer
        }
        // Only pair the pager with the ListViewKit surface. The pager's own
        // shouldBegin direction check rejects vertical starts; galleries and
        // UIKit's navigation pop keep their existing arbitration.
        guard gestureRecognizer === panGestureRecognizer,
              let feed = other.view?.superview as? TimelineFeedView, feed.usesList else { return false }
        return other === feed.scrollView.panGestureRecognizer
    }

    private func isOutsideSystemEdges(_ point: CGPoint) -> Bool {
        guard let window else { return true }
        return point.x >= window.bounds.minX + 20 && point.x <= window.bounds.maxX - 20
    }

    func acceptsHorizontalPan(_ pan: UIPanGestureRecognizer) -> Bool {
        guard pageCount > 1, panGestureRecognizer.isEnabled, bounds.width > 0 else { return false }
        let translation = pan.translation(in: self)
        // Translation is shared by both recognizers and more stable than instantaneous velocity.
        guard abs(translation.x) > abs(translation.y) * 1.4 else { return false }
        if !allowsEdgeResistance {
            let displayedX = displayedOffsetX
            if translation.x > 0, displayedX <= 0.5 { return false }
            if translation.x < 0, displayedX >= lastOffsetX - 0.5 { return false }
        }

        // Start-boundary and descendant checks give system edge gestures and inline galleries priority.
        let point = pan.location(in: self)
        let start = CGPoint(x: point.x - translation.x, y: point.y - translation.y)
        guard isOutsideSystemEdges(convert(start, to: window)) else { return false }
        var hit = hitTest(start, with: nil)
        while let view = hit, view !== self, !(view.superview is TimelineFeedView) {
            let hasOwnSwipe = view.gestureRecognizers?.contains { $0.isEnabled && ($0 is UIPanGestureRecognizer || $0 is UISwipeGestureRecognizer) } ?? false
            // Non-scrollable UITextView links must not block timeline horizontal paging.
            let isScrollableContainer = (view as? UIScrollView)?.isScrollEnabled == true
            if isScrollableContainer || hasOwnSwipe { return false }
            hit = view.superview
        }
        return true
    }

    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        switch direction {
        case .left: onAccessibilityPage?(1) ?? false
        case .right: onAccessibilityPage?(-1) ?? false
        default: super.accessibilityScroll(direction)
        }
    }
}

/// A single-tap recognizer that fails immediately once finger travel exceeds
/// tap slop in window coordinates, so drags (including ones ignored by a pager,
/// vertical scroll view, or edge gate) can never fire as a tap on release.
final class StrictTapGestureRecognizer: UITapGestureRecognizer {
    var maximumMovement: CGFloat = 10
    private var initialWindowPoint: CGPoint?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard touches.count == 1, let touch = touches.first else {
            state = .failed
            return
        }
        initialWindowPoint = touch.location(in: nil)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let start = initialWindowPoint, let touch = touches.first else {
            state = .failed
            return
        }
        let current = touch.location(in: nil)
        if hypot(current.x - start.x, current.y - start.y) > maximumMovement {
            state = .failed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if let start = initialWindowPoint, let touch = touches.first {
            let current = touch.location(in: nil)
            if hypot(current.x - start.x, current.y - start.y) > maximumMovement {
                state = .failed
                return
            }
            if let view, !view.bounds.contains(touch.location(in: view)) {
                state = .failed
                return
            }
        }
        super.touchesEnded(touches, with: event)
    }

    override func reset() {
        super.reset()
        initialWindowPoint = nil
    }
}

extension UIView {
    var enclosingTimelinePager: TimelinePager? {
        var ancestor = superview
        while let view = ancestor {
            if let pager = view as? TimelinePager { return pager }
            ancestor = view.superview
        }
        return nil
    }

    func isTimelineScrollPan(_ other: UIGestureRecognizer) -> Bool {
        if let pager = enclosingTimelinePager, other === pager.panGestureRecognizer {
            return true
        }
        guard let scrollView = other.view as? UIScrollView else { return false }
        return other === scrollView.panGestureRecognizer && scrollView.superview is TimelineFeedView
    }
}

/// A feed tile can be wider than a swipe. Touch-up-inside alone is not a tap,
/// especially when the pager moves the button underneath the finger.
final class TimelineAwareImagePreviewButton: UIButton, UIGestureRecognizerDelegate {
    override init(frame: CGRect) {
        super.init(frame: frame)
        let tap = StrictTapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.allowedPressTypes = []
        tap.delegate = self
        addGestureRecognizer(tap)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func gestureRecognizer(_: UIGestureRecognizer, shouldReceive _: UITouch) -> Bool {
        guard let pager = enclosingTimelinePager else { return false }
        // A contact that catches the moving pager is not an image tap, even
        // if it stops deceleration before lifting. Evaluate each new touch.
        return !pager.isMoving
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
        isTimelineScrollPan(other)
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        guard isEnabled, let pager = enclosingTimelinePager, !pager.isMoving,
              point(inside: tap.location(in: self), with: nil) else { return }
        sendActions(for: .touchUpInside)
    }

    override func sendAction(_ action: Selector, to target: Any?, for event: UIEvent?) {
        // In the timeline, only the tap recognizer may turn a physical touch
        // into a button action. Keep keyboard/programmatic activation native.
        if event?.type == .touches, enclosingTimelinePager != nil { return }
        super.sendAction(action, to: target, for: event)
    }

    override func accessibilityActivate() -> Bool {
        guard enclosingTimelinePager != nil else { return super.accessibilityActivate() }
        guard isEnabled else { return false }
        sendActions(for: .touchUpInside)
        return true
    }
}
