//
//  ImagePreviewController.swift
//  Kimis
//

import SDWebImage
import UIKit

final class ImagePreviewController: UIViewController, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    struct Item {
        // A nil URL means the caller supplied an already-loaded image. In particular,
        // inline body images must never be re-requested with the attachment transport.
        let url: URL?
        var image: UIImage? = nil
        var data: Data? = nil
        var alt: String? = nil
    }

    private let items: [Item]
    private var initialImage: UIImage?
    private var index: Int
    private var pages: [Int: ImagePreviewPage] = [:]
    private var pageSize: CGSize = .zero
    private var layingOutPages = false
    private var closing = false
    private let returnFocus: (() -> UIView?)?

    private let pager = ImagePreviewPager()
    private let counter = UILabel()
    private let closeButton = UIButton(type: .system)
    private let moreButton = UIButton(type: .system)
    private lazy var pull = UIPanGestureRecognizer(target: self, action: #selector(pulledDown(_:)))

    init(items: [Item], startingAt index: Int = 0, initialImage: UIImage? = nil, returnFocus: (() -> UIView?)? = nil) {
        precondition(items.indices.contains(index))
        self.items = items
        self.index = index
        self.initialImage = initialImage
        self.returnFocus = returnFocus
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        modalTransitionStyle = .crossDissolve
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var canBecomeFirstResponder: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.accessibilityViewIsModal = true
        pager.delegate = self
        pager.isPagingEnabled = true
        pager.isDirectionalLockEnabled = true
        pager.showsHorizontalScrollIndicator = false
        pager.showsVerticalScrollIndicator = false
        pager.contentInsetAdjustmentBehavior = .never
        pager.semanticContentAttribute = .forceLeftToRight
        pager.panGestureRecognizer.maximumNumberOfTouches = 1
        view.addSubview(pager)
        pull.maximumNumberOfTouches = 1
        pull.delegate = self
        view.addGestureRecognizer(pull)
        pager.panGestureRecognizer.require(toFail: pull)

        configure(closeButton, symbol: "xmark", label: String(localized: "Close Image Viewer"))
        configure(moreButton, symbol: "ellipsis", label: String(localized: "Image Actions"))
        closeButton.addTarget(self, action: #selector(close), for: .touchUpInside)
        moreButton.showsMenuAsPrimaryAction = true

        counter.textColor = .white
        counter.backgroundColor = UIColor.black.withAlphaComponent(0.65)
        counter.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        counter.textAlignment = .center
        counter.layer.cornerRadius = 14
        counter.clipsToBounds = true
        counter.isAccessibilityElement = true
        counter.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(counter)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            closeButton.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            moreButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            closeButton.topAnchor.constraint(equalTo: safe.topAnchor, constant: 8),
            moreButton.topAnchor.constraint(equalTo: closeButton.topAnchor),
            counter.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            counter.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            counter.heightAnchor.constraint(equalToConstant: 28),
            counter.widthAnchor.constraint(greaterThanOrEqualToConstant: 66),
        ])
        updateChrome()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
        UIAccessibility.post(notification: .screenChanged, argument: closeButton)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard view.bounds.size != pageSize, !view.bounds.isEmpty else { return }
        layingOutPages = true
        pageSize = view.bounds.size
        pager.transform = .identity
        view.backgroundColor = .black
        pager.frame = view.bounds
        pager.contentSize = CGSize(width: pageSize.width * CGFloat(items.count), height: pageSize.height)
        pages.forEach { $0.value.frame = frame(for: $0.key) }
        pager.setContentOffset(CGPoint(x: frame(for: index).minX, y: 0), animated: false)
        activatePage(at: index)
        layingOutPages = false
    }

    private func configure(_ button: UIButton, symbol: String, label: String) {
        button.setImage(UIImage(systemName: symbol), for: .normal)
        button.tintColor = .white
        button.backgroundColor = UIColor.black.withAlphaComponent(0.65)
        button.layer.cornerRadius = 22
        button.accessibilityLabel = label
        button.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(button)
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 44),
            button.heightAnchor.constraint(equalTo: button.widthAnchor),
        ])
    }

    private func frame(for index: Int) -> CGRect {
        CGRect(x: CGFloat(index) * pageSize.width, y: 0, width: pageSize.width, height: pageSize.height)
    }

    @discardableResult
    private func installPage(at index: Int, placeholder: UIImage? = nil) -> ImagePreviewPage {
        if let page = pages[index] { return page }
        let page = ImagePreviewPage(item: items[index], placeholder: placeholder)
        page.frame = frame(for: index)
        page.accessibilityElementsHidden = index != self.index
        if items.indices.contains(index - 1) {
            page.addAccessibilityAction(String(localized: "Previous Image")) { [weak self] in self?.move(by: -1) ?? false }
        }
        if items.indices.contains(index + 1) {
            page.addAccessibilityAction(String(localized: "Next Image")) { [weak self] in self?.move(by: 1) ?? false }
        }
        page.zoomChanged = { [weak self] in self?.updateGestures() }
        page.exportAvailabilityChanged = { [weak self] in
            guard let self, self.index == index else { return }
            self.updateChrome()
        }
        pages[index] = page
        pager.addSubview(page)
        return page
    }

    private var currentPage: ImagePreviewPage? { pages[index] }

    private func activatePage(at newIndex: Int) {
        let changed = newIndex != index
        // Only keep the settled page's request and decoded result. The other views
        // exist briefly as placeholders while dragging, without starting downloads.
        for oldIndex in Array(pages.keys) where oldIndex != newIndex {
            pages.removeValue(forKey: oldIndex)?.removeFromSuperview()
        }
        let firstPage = currentPage == nil && !changed
        index = newIndex
        let page = installPage(at: newIndex, placeholder: firstPage ? initialImage : nil)
        initialImage = nil
        page.accessibilityElementsHidden = false
        page.loadIfNeeded()
        updateChrome()
        updateGestures()
        if changed { UIAccessibility.post(notification: .pageScrolled, argument: counter.accessibilityLabel) }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !layingOutPages, pageSize.width > 0 else { return }
        let position = scrollView.contentOffset.x / pageSize.width
        let visible = [Int(floor(position)), Int(ceil(position))].filter { items.indices.contains($0) }
        for oldIndex in Array(pages.keys) where oldIndex != index && !visible.contains(oldIndex) {
            pages.removeValue(forKey: oldIndex)?.removeFromSuperview()
        }
        for visibleIndex in visible { installPage(at: visibleIndex) }
    }

    func scrollViewDidEndDecelerating(_: UIScrollView) { settlePage() }
    func scrollViewDidEndScrollingAnimation(_: UIScrollView) { settlePage() }

    func scrollViewDidEndDragging(_: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { settlePage() }
    }

    private func settlePage() {
        guard !layingOutPages, pageSize.width > 0 else { return }
        let next = Int((pager.contentOffset.x / pageSize.width).rounded())
        activatePage(at: min(max(0, next), items.count - 1))
    }

    private func updateChrome() {
        counter.isHidden = items.count == 1
        let position = (index + 1).formatted()
        let count = items.count.formatted()
        counter.text = "  \(position) / \(count)  "
        counter.accessibilityLabel = String(localized: "Image \(position) of \(count)")
        let shareAttributes: UIMenuElement.Attributes = currentPage?.canShare == true ? [] : [.disabled]
        let saveAttributes: UIMenuElement.Attributes = currentPage?.originalData != nil ? [] : [.disabled]
        moreButton.menu = UIMenu(children: [
            UIAction(title: String(localized: "Share Image"), image: UIImage(systemName: "square.and.arrow.up"), attributes: shareAttributes) { [weak self] _ in self?.export(save: false) },
            UIAction(title: String(localized: "Save Image"), image: UIImage(systemName: "arrow.down.to.line"), attributes: saveAttributes) { [weak self] _ in self?.export(save: true) },
        ])
    }

    private func updateGestures() {
        let canPage = items.count > 1 && currentPage?.blocksPaging != true
        if pager.panGestureRecognizer.isEnabled != canPage { pager.panGestureRecognizer.isEnabled = canPage }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === pull, !closing, !pager.isDragging, !pager.isDecelerating,
              currentPage?.blocksPaging != true else { return false }
        let velocity = pull.velocity(in: view)
        return velocity.y > abs(velocity.x)
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // Do not intercept controls (close, menu, retry) with the dismiss recognizer.
        var target = touch.view
        while let descendant = target {
            if descendant is UIControl { return false }
            target = descendant.superview
        }
        return true
    }

    @objc private func pulledDown(_ gesture: UIPanGestureRecognizer) {
        let distance = max(0, gesture.translation(in: view).y)
        switch gesture.state {
        case .changed:
            pager.transform = CGAffineTransform(translationX: 0, y: distance)
            view.backgroundColor = UIColor.black.withAlphaComponent(1 - min(0.65, distance / 360))
        case .ended where distance > 110 || (distance > 40 && gesture.velocity(in: view).y > 650):
            close()
        case .ended, .cancelled, .failed:
            UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.pager.transform = .identity
                self.view.backgroundColor = .black
            }
        default: break
        }
    }

    override var keyCommands: [UIKeyCommand]? {
        let commands = [
            UIKeyCommand(input: UIKeyCommand.inputLeftArrow, modifierFlags: [], action: #selector(showPreviousImage)),
            UIKeyCommand(input: UIKeyCommand.inputRightArrow, modifierFlags: [], action: #selector(showNextImage)),
            UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(close)),
        ]
        commands.forEach { $0.wantsPriorityOverSystemBehavior = true }
        return commands
    }

    @objc private func showPreviousImage() { _ = move(by: -1) }
    @objc private func showNextImage() { _ = move(by: 1) }

    private func move(by delta: Int) -> Bool {
        let target = index + delta
        guard !pager.isDragging, !pager.isDecelerating, items.indices.contains(target), pageSize.width > 0 else { return false }
        pager.setContentOffset(CGPoint(x: frame(for: target).minX, y: 0), animated: false)
        activatePage(at: target)
        return true
    }

    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        switch direction {
        case .left, .next: move(by: 1)
        case .right, .previous: move(by: -1)
        default: false
        }
    }

    override func accessibilityPerformEscape() -> Bool {
        close()
        return true
    }

    @objc private func close() {
        guard !closing else { return }
        closing = true
        let returnFocus = returnFocus
        dismiss(animated: true) {
            UIAccessibility.post(notification: .screenChanged, argument: returnFocus?())
        }
    }

    private func export(save: Bool) {
        guard !closing, !pager.isDragging, !pager.isDecelerating, let page = currentPage else { return }
        exportImage(data: page.originalData, fallback: page.standaloneImage, save: save, anchor: moreButton)
    }
}

private final class ImagePreviewPager: UIScrollView {
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer {
            let velocity = panGestureRecognizer.velocity(in: self)
            guard abs(velocity.x) > abs(velocity.y) else { return false }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}
