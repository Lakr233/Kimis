//
//  ImagePreviewController.swift
//  Kimis
//

import SDWebImage
import UIKit

final class ImagePreviewController: UIViewController, UIGestureRecognizerDelegate {
    struct Item {
        // A nil URL means the caller supplied an already-loaded image. In particular,
        // inline body images must never be re-requested with the attachment transport.
        let url: URL?
        var image: UIImage? = nil
        var data: Data? = nil
        var alt: String? = nil
    }

    private enum DragDirection { case horizontal, downward, ignored }

    private let items: [Item]
    private var initialImage: UIImage?
    private var index: Int
    private var pages: [Int: ImagePreviewPage] = [:]
    private var pageSize: CGSize = .zero
    private var dragDirection: DragDirection?
    private var settling: UIViewPropertyAnimator?
    private var closing = false
    private let returnFocus: (() -> UIView?)?

    private let pager = UIView()
    private let counter = UILabel()
    private let closeButton = UIButton(type: .system)
    private let moreButton = UIButton(type: .system)
    #if targetEnvironment(macCatalyst)
        private let previousButton = UIButton(type: .system)
        private let nextButton = UIButton(type: .system)
    #endif
    private lazy var drag = UIPanGestureRecognizer(target: self, action: #selector(dragged(_:)))

    init(items: [Item], startingAt index: Int = 0, initialImage: UIImage? = nil, returnFocus: (() -> UIView?)? = nil) {
        precondition(items.indices.contains(index))
        self.items = items
        self.index = index
        self.initialImage = initialImage
        self.returnFocus = returnFocus
        super.init(nibName: nil, bundle: nil)
        // Keep the presenting view behind the black backdrop during a pull.
        modalPresentationStyle = .overFullScreen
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
        pager.clipsToBounds = true
        view.addSubview(pager)
        drag.maximumNumberOfTouches = 1
        drag.delegate = self
        pager.addGestureRecognizer(drag)

        configure(closeButton, symbol: "xmark", label: String(localized: "Close Image Viewer"))
        configure(moreButton, symbol: "ellipsis", label: String(localized: "Image Actions"))
        closeButton.addTarget(self, action: #selector(close), for: .touchUpInside)
        moreButton.showsMenuAsPrimaryAction = true
        #if targetEnvironment(macCatalyst)
            configure(previousButton, symbol: "chevron.left", label: String(localized: "Previous Image"))
            configure(nextButton, symbol: "chevron.right", label: String(localized: "Next Image"))
            previousButton.backgroundColor = UIColor.black.withAlphaComponent(0.55)
            nextButton.backgroundColor = UIColor.black.withAlphaComponent(0.55)
            previousButton.isPointerInteractionEnabled = true
            nextButton.isPointerInteractionEnabled = true
            previousButton.addTarget(self, action: #selector(showPreviousImage), for: .touchUpInside)
            nextButton.addTarget(self, action: #selector(showNextImage), for: .touchUpInside)
        #endif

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
        #if targetEnvironment(macCatalyst)
            NSLayoutConstraint.activate([
                previousButton.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
                previousButton.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
                nextButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
                nextButton.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            ])
        #endif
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
        // Use the entire black viewport, not the safe area that positions the chrome.
        // A resize interrupts any in-flight drag/snap without selecting another item.
        settling?.stopAnimation(true)
        settling = nil
        if dragDirection != nil { dragDirection = .ignored }
        pageSize = view.bounds.size
        pager.transform = .identity
        view.backgroundColor = .black
        pager.frame = view.bounds
        pages.forEach { $0.value.frame = frame(for: $0.key) }
        positionPager(at: frame(for: index).minX)
        activatePage(at: index)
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
        page.zoomChanged = { [weak self] in self?.pageZoomChanged(at: index) }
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
        if changed { UIAccessibility.post(notification: .pageScrolled, argument: counter.accessibilityLabel) }
    }

    private func positionPager(at offset: CGFloat) {
        pager.bounds.origin.x = offset
    }

    private func showPages(at offset: CGFloat) {
        let position = offset / pageSize.width
        let visible = [Int(floor(position)), Int(ceil(position))].filter { items.indices.contains($0) }
        for oldIndex in Array(pages.keys) where oldIndex != index && !visible.contains(oldIndex) {
            pages.removeValue(forKey: oldIndex)?.removeFromSuperview()
        }
        for visibleIndex in visible { installPage(at: visibleIndex) }
        positionPager(at: offset)
    }

    private func settle(on target: Int, animated: Bool) {
        installPage(at: target)
        let offset = frame(for: target).minX
        let reset = {
            self.positionPager(at: offset)
            self.pager.transform = .identity
            self.view.backgroundColor = .black
        }
        guard animated, !UIAccessibility.isReduceMotionEnabled,
              pager.bounds.origin.x != offset || pager.transform != .identity else {
            reset()
            activatePage(at: target)
            return
        }
        let snap = UIViewPropertyAnimator(duration: 0.24, curve: .easeOut, animations: reset)
        settling = snap
        snap.addCompletion { [weak self] _ in
            guard let self else { return }
            self.settling = nil
            if !self.closing { self.activatePage(at: target) }
        }
        snap.startAnimation()
    }

    private func updateChrome() {
        counter.isHidden = items.count == 1
        #if targetEnvironment(macCatalyst)
            previousButton.isHidden = items.count <= 1 || index <= 0
            nextButton.isHidden = items.count <= 1 || index >= items.count - 1
        #endif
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

    private var isInteracting: Bool { dragDirection != nil || settling != nil }

    private func pageZoomChanged(at pageIndex: Int) {
        guard pageIndex == index, currentPage?.blocksPaging == true,
              let dragDirection, dragDirection != .ignored else { return }
        // A second finger can start the native pinch even after the first finger
        // moved. Restore the same page and suppress the rest of this drag.
        self.dragDirection = .ignored
        settle(on: index, animated: false)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        gestureRecognizer === drag && !closing && !isInteracting && pageSize.width > 0 && currentPage?.blocksPaging != true
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        other === currentPage?.pinchGestureRecognizer
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // Let controls, including retry, keep their own touch sequence.
        var target = touch.view
        while let descendant = target {
            if descendant is UIControl { return false }
            target = descendant.superview
        }
        return true
    }

    @objc private func dragged(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: view)
        let velocity = gesture.velocity(in: view)
        if gesture.state == .began {
            // Lock at the recognition threshold, never from a later change in velocity.
            let initial = translation == .zero ? velocity : translation
            if abs(initial.x) > abs(initial.y) {
                dragDirection = items.count > 1 ? .horizontal : .ignored
            } else {
                dragDirection = initial.y > 0 ? .downward : .ignored
            }
        }
        guard let direction = dragDirection, !closing else { return }
        switch gesture.state {
        case .began, .changed:
            switch direction {
            case .horizontal:
                let lower = frame(for: max(0, index - 1)).minX
                let upper = frame(for: min(index + 1, items.count - 1)).minX
                showPages(at: min(max(frame(for: index).minX - translation.x, lower), upper))
            case .downward:
                let distance = max(0, translation.y)
                pager.transform = CGAffineTransform(translationX: 0, y: distance)
                view.backgroundColor = UIColor.black.withAlphaComponent(1 - min(0.65, distance / 360))
            case .ignored: break
            }
        case .ended:
            dragDirection = nil
            switch direction {
            case .horizontal:
                let distance = translation.x
                let flick = abs(distance) > 24 && abs(velocity.x) > 500 && distance * velocity.x > 0
                let delta = abs(distance) >= pageSize.width / 2 || flick ? (distance < 0 ? 1 : -1) : 0
                settle(on: min(max(0, index + delta), items.count - 1), animated: true)
            case .downward:
                let distance = translation.y
                if distance > 110 || (distance > 40 && velocity.y > 650) { close() }
                else { settle(on: index, animated: true) }
            case .ignored: break
            }
        case .cancelled, .failed:
            dragDirection = nil
            if direction != .ignored { settle(on: index, animated: true) }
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
        guard !closing, !isInteracting, items.indices.contains(target), pageSize.width > 0 else { return false }
        settle(on: target, animated: false)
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
        guard !closing, !isInteracting, let page = currentPage else { return }
        exportImage(data: page.originalData, fallback: page.standaloneImage, save: save, anchor: moreButton)
    }
}
