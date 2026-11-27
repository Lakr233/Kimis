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
    private var statusSubscription: AnyCancellable?

    var feedBottomInset: CGFloat { 0 }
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

        view.addSubview(tabStrip)
        tabStrip.snp.makeConstraints { make in
            make.top.leading.trailing.equalTo(view.safeAreaLayoutGuide)
        }
        tabStrip.onSelect = { [weak self] endpoint in self?.select(endpoint, animated: true) }

        view.addSubview(pager)
        pager.snp.makeConstraints { make in
            make.top.equalTo(tabStrip.snp.bottom)
            make.leading.trailing.bottom.equalTo(view.safeAreaLayoutGuide)
        }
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
        view.addSubview(separator)
        separator.snp.makeConstraints { make in
            make.leading.trailing.equalTo(tabStrip)
            make.top.equalTo(tabStrip.snp.bottom)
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
        selectedEndpoint = endpoint
        if let endpoint { _ = preparePage(for: endpoint) }
        updatePageActivity()
        if changed {
            tabStrip.updateSelection(endpoint, animated: animated)
            updateStatus(for: endpoint)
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

    private func updateStatus(for endpoint: Endpoint?) {
        statusSubscription = nil
        setFeedUpdating(false)
        guard let endpoint else { return }
        statusSubscription = source?.timeline(for: endpoint).$updating
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] updating in
                guard self?.selectedEndpoint == endpoint else { return }
                self?.setFeedUpdating(updating)
            }
    }

    func setFeedUpdating(_: Bool) {}

    func scrollSelectedFeedToTop() {
        guard let selectedEndpoint, let table = pages[selectedEndpoint]?.table else { return }
        table.setContentOffset(CGPoint(x: 0, y: -table.adjustedContentInset.top), animated: true)
    }

    private func preparePage(for endpoint: Endpoint) -> FeedPage? {
        if let page = pages[endpoint] { return page }
        guard let source else { return nil }
        let page = FeedPage(timeline: source.timeline(for: endpoint), bottomInset: feedBottomInset)
        page.accessibilityElementsHidden = true
        page.table.panGestureRecognizer.require(toFail: pager.panGestureRecognizer)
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
        }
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

private final class FeedPage: UIView {
    let table: TimelineTableView
    private let guider = NoteTableView.NewItemGuider()

    init(timeline: TimelineSource, bottomInset: CGFloat) {
        table = TimelineTableView(timeline: timeline)
        super.init(frame: .zero)
        clipsToBounds = true
        addSubview(table)
        table.snp.makeConstraints { make in make.edges.equalToSuperview() }
        table.contentInset.bottom = bottomInset
        table.guider = guider
        addSubview(guider)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let inset = IH.preferredPadding(usingWidth: bounds.width)
        let size = guider.intrinsicContentSize
        guider.frame = CGRect(x: bounds.width - size.width - inset, y: inset, width: size.width, height: size.height)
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
        let pan = panGestureRecognizer
        let velocity = pan.velocity(in: self)
        guard abs(velocity.x) > abs(velocity.y) * 1.25 else { return false }

        // Start-boundary and descendant checks give system edge gestures and inline galleries priority.
        let translation = pan.translation(in: self)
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
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        switch direction {
        case .left: onAccessibilityPage?(1) ?? false
        case .right: onAccessibilityPage?(-1) ?? false
        default: super.accessibilityScroll(direction)
        }
    }
}
