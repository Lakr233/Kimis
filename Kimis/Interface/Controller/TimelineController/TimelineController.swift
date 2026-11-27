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
    private let tabStrip = TimelineTabStrip()
    private let pager = TimelinePager()
    private let emptyLabel = UILabel()
    private var endpoints: [Endpoint] = []
    private var selectedEndpoint: Endpoint?
    private var pages: [Endpoint: FeedPage] = [:]
    private var laidOutSize: CGSize = .zero
    private var laidOutDirection: UIUserInterfaceLayoutDirection?
    private var isShowing = false
    private var swipeInProgress = false

    private var headerOffset: CGFloat = 0
    private var previousScrollPosition: CGFloat?
    private var visualEndpoints: [Endpoint] {
        view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? Array(endpoints.reversed()) : endpoints
    }

    init() {
        super.init(nibName: nil, bundle: nil)
        title = L10n.text("Timeline")
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()

        view.addSubview(pager)
        pager.snp.makeConstraints { make in
            make.top.leading.trailing.equalTo(view.safeAreaLayoutGuide)
            make.bottom.equalToSuperview()
        }

        view.addSubview(tabHeader)
        tabHeader.clipsToBounds = true
        tabHeader.addSubview(tabStrip)
        tabHeader.snp.makeConstraints { make in
            make.top.leading.trailing.equalTo(view.safeAreaLayoutGuide)
        }
        tabStrip.snp.makeConstraints { make in make.edges.equalToSuperview() }
        tabStrip.onSelect = { [weak self] endpoint in self?.select(endpoint, animated: true) }

        pager.delegate = self
        if let backGesture = navigationController?.interactivePopGestureRecognizer {
            pager.panGestureRecognizer.require(toFail: backGesture)
        }
        pager.onWindowChanged = { [weak self] attached in self?.setShowing(attached) }
        pager.onAccessibilityPage = { [weak self] step in
            guard let self, let selectedEndpoint,
                  let index = visualEndpoints.firstIndex(of: selectedEndpoint),
                  let next = visualEndpoints[safe: index + step] else { return false }
            select(next, animated: false)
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

        emptyLabel.text = L10n.text("🥲 Nothing Here")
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

    private func setShowing(_ showing: Bool) {
        guard isShowing != showing else { return }
        isShowing = showing
        if showing { updateEndpoints() } else { updatePageActivity() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = pager.bounds.size
        let direction = view.effectiveUserInterfaceLayoutDirection
        let hasChanged = laidOutSize != size || laidOutDirection != direction
        layoutPages()
        applyHeaderOffset()
        if hasChanged {
            laidOutSize = size
            laidOutDirection = direction
            positionPager(animated: false)
            tabStrip.revealSelection(selectedEndpoint, animated: false)
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            laidOutDirection = nil // Also reveal the selected button if the tab strip starts overflowing.
        }
    }

    private func updateEndpoints() {
        let available = source?.availableTimelineEndpoints ?? []
        if available != endpoints {
            endpoints = available
            tabStrip.setEndpoints(endpoints)
            pager.isScrollEnabled = endpoints.count > 1
            layoutPages()
            positionPager(animated: false)
        }
        emptyLabel.isHidden = !endpoints.isEmpty
        select(source?.timelineEndpoint, animated: false)
    }

    private func select(_ endpoint: Endpoint?, animated: Bool) {
        if let endpoint, !endpoints.contains(endpoint) { return }
        let changed = selectedEndpoint != endpoint
        if changed { previousScrollPosition = nil }
        selectedEndpoint = endpoint
        let table = endpoint.flatMap { preparePage(for: $0)?.table }
        updatePageActivity()
        if changed, let table { updateHeader(for: table) }
        if changed {
            tabStrip.updateSelection(endpoint, animated: animated)
            positionPager(animated: animated && !UIAccessibility.isReduceMotionEnabled)
        } else {
            // The strip can have new buttons even when the selected endpoint stays the same.
            tabStrip.updateSelection(endpoint, animated: false)
        }
        if isShowing, let endpoint { source?.selectTimeline(endpoint) }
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
        table.setContentOffset(CGPoint(x: 0, y: -table.adjustedContentInset.top), animated: true)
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
            page.table.panGestureRecognizer.require(toFail: backGesture)
        }
        pages[endpoint] = page
        pager.addSubview(page)
        layoutPages()
        return page
    }

    private func layoutPages() {
        let size = pager.bounds.size
        let order = visualEndpoints
        let contentSize = CGSize(width: size.width * CGFloat(order.count), height: size.height)
        if pager.contentSize != contentSize { pager.contentSize = contentSize }
        for (endpoint, page) in pages {
            guard let index = order.firstIndex(of: endpoint) else {
                page.isHidden = true
                continue
            }
            page.isHidden = false
            page.frame = CGRect(x: CGFloat(index) * size.width, y: 0, width: size.width, height: size.height)
            page.updateInsets(top: tabHeader.bounds.height, bottom: view.safeAreaInsets.bottom)
        }
    }

    private func updateHeader(for table: TimelineTableView) {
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
        if tabHeader.accessibilityElementsHidden != hidden { tabHeader.accessibilityElementsHidden = hidden }
        if tabHeader.isUserInteractionEnabled == hidden { tabHeader.isUserInteractionEnabled = !hidden }
    }

    private func positionPager(animated: Bool) {
        guard let selectedEndpoint, let index = visualEndpoints.firstIndex(of: selectedEndpoint) else { return }
        swipeInProgress = false
        let x = CGFloat(index) * pager.bounds.width
        // Adjacent taps slide; a distant tap jumps directly rather than passing through unvisited feeds.
        pager.setContentOffset(CGPoint(x: x, y: 0), animated: animated && abs(pager.contentOffset.x - x) <= pager.bounds.width)
    }

    private func endpointAtPagerOffset() -> Endpoint? {
        guard pager.bounds.width > 0 else { return nil }
        return visualEndpoints[safe: Int((pager.contentOffset.x / pager.bounds.width).rounded())]
    }

    func scrollViewWillBeginDragging(_: UIScrollView) {
        swipeInProgress = true
        guard let endpoint = endpointAtPagerOffset(), let index = visualEndpoints.firstIndex(of: endpoint) else { return }
        for neighbor in [index - 1, index + 1] {
            if let endpoint = visualEndpoints[safe: neighbor] { _ = preparePage(for: endpoint) }
        }
    }

    func scrollViewDidEndDragging(_: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { finishSwipe() }
    }

    func scrollViewDidEndDecelerating(_: UIScrollView) {
        finishSwipe()
    }

    private func finishSwipe() {
        guard swipeInProgress else { return }
        swipeInProgress = false
        if let endpoint = endpointAtPagerOffset(), endpoint != selectedEndpoint {
            select(endpoint, animated: false)
        }
    }
}

private final class TimelineHeader: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event), hit !== self else { return nil }
        return hit
    }
}

private final class FeedPage: UIView {
    let table: TimelineTableView
    private let guider = NoteTableView.NewItemGuider()
    private let feedStatus: TimelineFeedStatusView

    init(timeline: TimelineSource) {
        let table = TimelineTableView(timeline: timeline)
        self.table = table
        feedStatus = TimelineFeedStatusView(table: table)
        super.init(frame: .zero)
        clipsToBounds = true
        addSubview(table)
        table.snp.makeConstraints { make in make.edges.equalToSuperview() }
        addSubview(feedStatus)
        table.guider = guider
        addSubview(guider)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func updateInsets(top: CGFloat, bottom: CGFloat) {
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
        let inset = IH.preferredPadding(usingWidth: bounds.width)
        let top = table.contentInset.top
        let height = max(0, bounds.height - top - table.contentInset.bottom)
        feedStatus.frame = CGRect(x: 0, y: top, width: bounds.width, height: height)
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
        while let view = hit, view !== self, !(view is TimelineTableView) {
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
