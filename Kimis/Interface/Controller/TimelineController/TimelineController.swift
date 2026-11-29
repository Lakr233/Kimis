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

class TimelineController: ViewController, UIScrollViewDelegate {
    private typealias Endpoint = TimelineSource.Endpoint

    private let tabHeader = TimelineHeader()
    private let tabSafeAreaBackground = UIView()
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
    private var swipeInProgress = false
    private var swipeSettlementTimer: Timer?
    private var needsEndpointUpdate = false
    private var needsSelectionReveal = false
    private weak var firstFramePage: FeedPage?
    private var firstFrameDeadline: DispatchWorkItem?

    private var headerOffset: CGFloat = 0
    private var previousScrollPosition: CGFloat?
    private var visualEndpoints: [Endpoint] {
        view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? Array(endpoints.reversed()) : endpoints
    }

    var extendsFeedToTopEdge: Bool { false }

    init() {
        super.init(nibName: nil, bundle: nil)
        title = NSLocalizedString("Timeline", comment: "Navigation title for the Timeline screen")
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    deinit {
        swipeSettlementTimer?.invalidate()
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
        tabStrip.snp.makeConstraints { make in make.edges.equalToSuperview() }
        tabStrip.onSelect = { [weak self] endpoint in self?.select(endpoint, animated: true, userInitiated: true) }

        if extendsFeedToTopEdge {
            // Continue the visible tab chrome above the safe-area-pinned controls without intercepting touches.
            tabSafeAreaBackground.backgroundColor = tabStrip.backgroundColor
            tabSafeAreaBackground.isUserInteractionEnabled = false
            view.insertSubview(tabSafeAreaBackground, belowSubview: tabHeader)
            tabSafeAreaBackground.snp.makeConstraints { make in
                make.top.equalTo(pager.snp.top)
                make.leading.trailing.equalTo(tabHeader)
                make.bottom.equalTo(tabHeader.snp.top)
            }
        }

        pager.delegate = self
        if let backGesture = navigationController?.interactivePopGestureRecognizer {
            pager.panGestureRecognizer.require(toFail: backGesture)
        }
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
        tabStrip.addSubview(separator)
        separator.snp.makeConstraints { make in
            make.leading.trailing.equalTo(tabStrip.frameLayoutGuide)
            make.bottom.equalTo(tabStrip.frameLayoutGuide)
            make.height.equalTo(1 / max(traitCollection.displayScale, 1))
        }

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
            if swipeInProgress {
                endSwipe()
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
        guard !swipeInProgress else { return }
        let size = pager.bounds.size
        let direction = view.effectiveUserInterfaceLayoutDirection
        let insets = pageInsets
        let hasChanged = laidOutSize != size || laidOutDirection != direction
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
        guard !swipeInProgress else {
            needsEndpointUpdate = true
            return
        }
        needsEndpointUpdate = false
        let available = source?.availableTimelineEndpoints ?? []
        if available != endpoints {
            endpoints = available
            tabStrip.setEndpoints(endpoints)
            pager.isScrollEnabled = endpoints.count > 1
            layoutPages()
            // A retained selection can have a new index even when size and direction are unchanged.
            positionPager(animated: false)
        }
        emptyLabel.isHidden = !endpoints.isEmpty
        select(source?.timelineEndpoint, animated: false)
    }

    private func select(_ endpoint: Endpoint?, animated: Bool, userInitiated: Bool = false) {
        if let endpoint, !endpoints.contains(endpoint) { return }
        let interruptedSwipe = swipeInProgress
        if interruptedSwipe { endSwipe() }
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
            positionPager(animated: animated && !interruptedSwipe && !UIAccessibility.isReduceMotionEnabled)
        } else {
            // The strip can have new buttons even when the selected endpoint stays the same.
            tabStrip.updateSelection(endpoint, animated: false)
        }
        if interruptedSwipe, !changed { positionPager(animated: false) }
        if isShowing, let endpoint, let source {
            source.selectTimeline(endpoint)
            // If a server capability changed during the swipe, stage the new neighbors after reconciliation.
            if source.availableTimelineEndpoints == endpoints { prepareNeighbors(of: endpoint) }
        }
        if interruptedSwipe, needsEndpointUpdate { updateEndpoints() }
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
        if let backGesture = navigationController?.interactivePopGestureRecognizer {
            page.table.scrollView.panGestureRecognizer.require(toFail: backGesture)
        }
        pages[endpoint] = page
        pager.addSubview(page)
        page.table.setRowImagesAllowed(showsRowImages)
        if let index = visualEndpoints.firstIndex(of: endpoint) {
            layoutPage(page, at: index, size: pager.bounds.size, insets: pageInsets)
        }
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
        let contentSize = CGSize(width: size.width * CGFloat(order.count), height: size.height)
        if pager.contentSize != contentSize { pager.contentSize = contentSize }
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
        guard let selectedEndpoint, let index = visualEndpoints.firstIndex(of: selectedEndpoint) else { return }
        let x = CGFloat(index) * pager.bounds.width
        // Adjacent taps slide; a distant tap jumps directly rather than passing through unvisited feeds.
        pager.setContentOffset(CGPoint(x: x, y: 0), animated: animated && abs(pager.contentOffset.x - x) <= pager.bounds.width)
    }

    func scrollViewWillBeginDragging(_: UIScrollView) {
        stopWatchingSwipeSettlement()
        // Both neighbors are already mounted; do not create pages or commit table reloads under the gesture.
        swipeInProgress = true
        for page in pages.values { page.table.setPagerUpdatesDeferred(true) }
    }

    func scrollViewDidEndDragging(_: UIScrollView, willDecelerate decelerate: Bool) {
        guard swipeInProgress else { return }
        if decelerate {
            watchSwipeSettlement()
        } else {
            finishSwipe()
        }
    }

    func scrollViewDidEndDecelerating(_: UIScrollView) {
        guard swipeInProgress else { return }
        if pager.isTracking || pager.isDragging {
            if !pager.isDragging { watchSwipeSettlement() }
        } else {
            finishSwipe()
        }
    }

    private func watchSwipeSettlement() {
        guard swipeSettlementTimer == nil else { return }
        // A touch can stop deceleration without an end callback or a new horizontal drag.
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            guard let self, !pager.isTracking, !pager.isDragging, !pager.isDecelerating else { return }
            finishSwipe()
        }
        swipeSettlementTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopWatchingSwipeSettlement() {
        swipeSettlementTimer?.invalidate()
        swipeSettlementTimer = nil
    }

    private func endSwipe() {
        stopWatchingSwipeSettlement()
        swipeInProgress = false
        for page in pages.values { page.table.setPagerUpdatesDeferred(false) }
        view.setNeedsLayout()
    }

    private func finishSwipe() {
        guard swipeInProgress else { return }
        let order = laidOutDirection == .rightToLeft ? Array(endpoints.reversed()) : endpoints
        let width = laidOutSize.width
        let endpoint = width > 0 ? order[safe: Int((pager.contentOffset.x / width).rounded())] : nil
        endSwipe()
        if let endpoint, endpoint != selectedEndpoint, source?.availableTimelineEndpoints.contains(endpoint) == true {
            select(endpoint, animated: false, userInitiated: true)
        } else {
            positionPager(animated: false)
        }
        if needsEndpointUpdate { updateEndpoints() }
    }
}

private final class TimelineHeader: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event), hit !== self else { return nil }
        return hit
    }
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
        guider.frame = CGRect(x: bounds.width - size.width - inset, y: table.contentInset.top + inset, width: size.width, height: size.height)
    }
}

private final class TimelinePager: UIScrollView {
    var onAccessibilityPage: ((Int) -> Bool)?
    var onWindowChanged: ((Bool) -> Void)?

    init() {
        super.init(frame: .zero)
        contentInsetAdjustmentBehavior = .never
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        scrollsToTop = false
        bounces = false
        isPagingEnabled = true
        isDirectionalLockEnabled = true
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onWindowChanged?(window != nil)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panGestureRecognizer else {
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
        return acceptsHorizontalPan(panGestureRecognizer) && super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    @objc func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        // Only pair the pager with the ListViewKit surface. The pager's own
        // shouldBegin direction check rejects vertical starts; galleries and
        // UIKit's navigation pop keep their existing arbitration.
        guard gestureRecognizer === panGestureRecognizer,
              let feed = other.view?.superview as? TimelineFeedView, feed.usesList else { return false }
        return other === feed.scrollView.panGestureRecognizer
    }

    func acceptsHorizontalPan(_ pan: UIPanGestureRecognizer) -> Bool {
        guard isScrollEnabled, bounds.width > 0 else { return false }
        let translation = pan.translation(in: self)
        // Translation is shared by both recognizers and more stable than instantaneous velocity.
        guard abs(translation.x) > abs(translation.y) * 1.6 else { return false }
        let maxX = max(0, contentSize.width - bounds.width)
        if translation.x > 0, contentOffset.x <= 0.5 { return false }
        if translation.x < 0, contentOffset.x >= maxX - 0.5 { return false }

        // Start-boundary and descendant checks give system edge gestures and inline galleries priority.
        let point = pan.location(in: self)
        let start = CGPoint(x: point.x - translation.x, y: point.y - translation.y)
        if let window {
            let x = convert(start, to: window).x
            guard x >= window.bounds.minX + 20, x <= window.bounds.maxX - 20 else { return false }
        }
        var hit = hitTest(start, with: nil)
        while let view = hit, view !== self, !(view.superview is TimelineFeedView) {
            let hasOwnSwipe = view.gestureRecognizers?.contains { $0.isEnabled && ($0 is UIPanGestureRecognizer || $0 is UISwipeGestureRecognizer) } ?? false
            if view is UIScrollView || hasOwnSwipe { return false }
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

/// A feed tile can be wider than a swipe. Touch-up-inside alone is not a tap,
/// especially when the pager moves the button underneath the finger.
final class TimelineAwareImagePreviewButton: UIButton, UIGestureRecognizerDelegate {
    private var timelinePager: TimelinePager? {
        var ancestor = superview
        while let view = ancestor {
            if let pager = view as? TimelinePager { return pager }
            ancestor = view.superview
        }
        return nil
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.allowedPressTypes = []
        tap.delegate = self
        addGestureRecognizer(tap)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func gestureRecognizer(_: UIGestureRecognizer, shouldReceive _: UITouch) -> Bool {
        guard let pager = timelinePager else { return false }
        // A contact that catches the moving pager is not an image tap, even
        // if it stops deceleration before lifting. Evaluate each new touch.
        return !pager.isDragging && !pager.isDecelerating
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
        guard let pager = timelinePager, let scrollView = other.view as? UIScrollView,
              other === scrollView.panGestureRecognizer else { return false }
        return scrollView === pager || scrollView.superview is TimelineFeedView
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        guard isEnabled, let pager = timelinePager, !pager.isDragging, !pager.isDecelerating,
              point(inside: tap.location(in: self), with: nil) else { return }
        sendActions(for: .touchUpInside)
    }

    override func sendAction(_ action: Selector, to target: Any?, for event: UIEvent?) {
        // In the timeline, only the tap recognizer may turn a physical touch
        // into a button action. Keep keyboard/programmatic activation native.
        if event?.type == .touches, timelinePager != nil { return }
        super.sendAction(action, to: target, for: event)
    }

    override func accessibilityActivate() -> Bool {
        guard timelinePager != nil else { return super.accessibilityActivate() }
        guard isEnabled else { return false }
        sendActions(for: .touchUpInside)
        return true
    }
}
