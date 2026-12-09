//
//  LLNavController.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/2.
//

import Combine
import UIKit

// attach a customized view to the right of the navigation bar
protocol LLNavControllerAttachable {
    func determineTransparentRequest() -> Bool
    func determineAccentColor() -> UIColor?
    func determineTitleShouldShow() -> Bool
    func collapsesRootNavigationBar() -> Bool
    func usesNativeNavigationBar() -> Bool

    func createRightBarView() -> UIView?
    func determineRightBarWidth() -> CGFloat?
}

extension LLNavControllerAttachable {
    func determineTransparentRequest() -> Bool { false }
    func determineAccentColor() -> UIColor? { nil }
    func determineTitleShouldShow() -> Bool { true }
    func collapsesRootNavigationBar() -> Bool { false }
    func usesNativeNavigationBar() -> Bool { false }
    func createRightBarView() -> UIView? { nil }
    func determineRightBarWidth() -> CGFloat? { nil }
}

// Only opt in list roots: pushed pages must keep their custom back button visible.
@MainActor
protocol LLNavScrollableRoot: AnyObject {
    var rootHeaderScrollView: UIScrollView { get }
}

class LLNavController: ViewController, UINavigationControllerDelegate, UIGestureRecognizerDelegate {
    let associatedNavigationController: UINavigationController

    var timer: Timer?

    init(rootViewController: UIViewController) {
        associatedNavigationController = .init(rootViewController: rootViewController)
        if let boundaryView = associatedNavigationController.view.subviews[safe: 0] {
            boundaryView.clipsToBounds = false
        } else {
            assertionFailure()
        }
        super.init(nibName: nil, bundle: nil)
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.updateAppearances()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError()
    }

    deinit {
        timer?.invalidate()
    }

    var viewControllers: [UIViewController] {
        associatedNavigationController.viewControllers
    }

    let headerContainer = UIView()

    let blurBackground: UIVisualEffectView = {
        let effect = UIBlurEffect(style: .dark)
        let view = UIVisualEffectView(effect: effect)
        return view
    }()

    let blurBackgroundColor: UIView = {
        let view = UIView()
        view.backgroundColor = .platformBackground
        return view
    }()

    let separator = UIView()

    let titleContainer: UIView = .init()

    let titleLabel: UILabel = {
        let view = UILabel()
        view.text = "Misskey"
        view.textAlignment = .left
        view.textColor = .systemBlackAndWhite
        view.font = .systemFont(ofSize: 20, weight: .semibold)
        return view
    }()

    @DefaultButton(icon: {
        let configure = UIImage.SymbolConfiguration(
            pointSize: 24,
            weight: .semibold,
        )
        return UIImage(
            systemName: "arrow.left",
            withConfiguration: configure,
        )
    }())
    var backButton: UIButton

    let dragableArea = UIView()

    let rightView = UIView()

    let titleLineHeight: CGFloat = 50
    private var headerContentInset: CGFloat { titleLineHeight + 0.5 }
    private var rootHeaderCollapsed = false
    private var nativeNavigationBarActive = false
    private var isTransitioningHeader = false
    private var transitionGeneration = UUID()
    private var blurFadeGeneration = UUID()
    private var scrollHeaderHeight: NSLayoutConstraint?
    private var scrollObservation: NSKeyValueObservation?
    private var scrollHeaderActive = false
    private var scrollHeaderOffset: CGFloat = 0
    private var previousScrollPosition: CGFloat?
    var padding = IH.preferredViewPadding()

    override func viewDidLoad() {
        super.viewDidLoad()

        view.clipsToBounds = true

        addChildViewController(associatedNavigationController, toContainerView: view)
        associatedNavigationController.delegate = self
        associatedNavigationController.navigationBar.prefersLargeTitles = false
        associatedNavigationController.interactivePopGestureRecognizer?.delegate = self
        if let root = associatedNavigationController.topViewController {
            let native = usesNativeBar(for: root)
            root.navigationItem.hidesBackButton = !native
            associatedNavigationController.setNavigationBarHidden(!native, animated: false)
        } else {
            associatedNavigationController.setNavigationBarHidden(true, animated: false)
        }
        associatedNavigationController.view.clipsToBounds = false
        associatedNavigationController.view.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }

        view.addSubview(headerContainer)
        headerContainer.clipsToBounds = false
        headerContainer.addSubview(blurBackgroundColor)
        headerContainer.addSubview(blurBackground)
        #if targetEnvironment(macCatalyst)
            // Keep inline headers and their window-drag target stably visible on desktop.
            let scrollableRoot: LLNavScrollableRoot? = nil
        #else
            let scrollableRoot = viewControllers.first as? LLNavScrollableRoot
        #endif
        let titleHost: UIView
        if scrollableRoot != nil {
            // Clip title controls at the safe-area edge without moving the status-area backdrop.
            let clipView = UIView()
            clipView.clipsToBounds = true
            headerContainer.addSubview(clipView)
            clipView.snp.makeConstraints { make in
                make.top.equalTo(view.safeAreaLayoutGuide)
                make.left.right.equalToSuperview()
            }
            let height = clipView.heightAnchor.constraint(equalToConstant: titleLineHeight)
            height.isActive = true
            scrollHeaderHeight = height
            titleHost = clipView
        } else {
            titleHost = headerContainer
        }
        titleHost.addSubview(titleContainer)
        titleHost.addSubview(rightView)
        headerContainer.addSubview(separator)
        headerContainer.addSubview(dragableArea)
        titleContainer.addSubview(titleLabel)
        titleContainer.addSubview(backButton)

        headerContainer.snp.makeConstraints { make in
            make.left.right.top.equalToSuperview()
            make.bottom.equalTo(separator.snp.bottom)
        }

        blurBackground.snp.makeConstraints { make in
            make.left.right.top.equalToSuperview()
            make.bottom.equalTo(titleContainer)
        }
        blurBackgroundColor.snp.makeConstraints { make in
            make.edges.equalTo(blurBackground)
        }

        separator.backgroundColor = .separator
        separator.snp.makeConstraints { make in
            make.left.right.equalTo(blurBackground)
            make.top.equalTo(blurBackground.snp.bottom).offset(-0.5)
            // catalyst seems to have bug on 0.5 point of size
            make.height.equalTo(1)
        }

        titleContainer.snp.makeConstraints { make in
            if scrollableRoot != nil {
                make.bottom.equalToSuperview()
            } else {
                make.top.equalTo(view.safeAreaLayoutGuide)
            }
            make.leading.trailing.equalTo(view.safeAreaLayoutGuide)
            make.height.equalTo(titleLineHeight)
        }

        titleLabel.snp.makeConstraints { make in
            make.centerY.equalToSuperview()
            make.left.equalTo(backButton.snp.right)
            make.right.equalToSuperview()
        }

        rightView.clipsToBounds = true
        rightView.snp.makeConstraints { make in
            make.centerY.equalTo(backButton.snp.centerY)
            make.height.equalTo(titleLineHeight)
            make.right.equalTo(titleContainer.snp.right).offset(-padding)
            make.width.equalTo(0)
        }

        backButton.snp.makeConstraints { make in
            make.centerY.equalToSuperview()
            make.left.equalToSuperview().inset(padding)
            make.top.bottom.equalToSuperview()
            make.width.equalTo(0)
        }
        backButton.alpha = 0
        backButton.imageView?.tintColor = .systemBlackAndWhite
        backButton.addTarget(self, action: #selector(popCurrent), for: .touchUpInside)
        backButton.isPointerInteractionEnabled = true

        dragableArea.snp.makeConstraints { make in
            make.left.equalTo(backButton.snp.right)
            make.top.equalToSuperview()
            if scrollableRoot != nil {
                make.bottom.equalTo(titleHost.snp.bottom)
            } else {
                make.bottom.equalTo(separator.snp.top)
            }
            make.right.equalTo(rightView.snp.left)
        }

        if let root = associatedNavigationController.topViewController {
            applySafeAreaInset(for: root)
            commitHeaderState(for: root)
            applyAppearance(for: root, animated: false)
        }
        if let scrollableRoot {
            viewControllers.first?.loadViewIfNeeded()
            observeRootScrollView(scrollableRoot.rootHeaderScrollView)
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(voiceOverStatusChanged),
                name: UIAccessibility.voiceOverStatusDidChangeNotification,
                object: nil,
            )
        }
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()

        switch traitCollection.userInterfaceStyle {
        case .light: blurBackground.effect = UIBlurEffect(style: .regular)
        case .dark: blurBackground.effect = UIBlurEffect(style: .dark)
        case .unspecified: fallthrough
        @unknown default: blurBackground.alpha = 0
        }
    }

    func syncProfileTitleVisibilityOnEntry() {
        guard let profile = associatedNavigationController.topViewController as? CurrentUserViewController else { return }
        let hideTitle = !profile.determineTitleShouldShow()
        UIView.performWithoutAnimation {
            titleLabel.layer.removeAnimation(forKey: "opacity")
            titleLabel.alpha = hideTitle ? 0 : 1
        }
        currentLayoutRequest.transparentTitle = hideTitle
    }

    @objc func popCurrent() {
        guard viewControllers.count > 1 else {
            return
        }
        associatedNavigationController.popViewController(animated: true)
    }

    func navigationController(_ navigation: UINavigationController, willShow destination: UIViewController, animated: Bool) {
        let generation = UUID()
        transitionGeneration = generation

        applySafeAreaInset(for: destination)
        syncNativeNavigationBar(for: destination, animated: animated)

        let wasCollapsed = rootHeaderCollapsed
        let willCollapse = collapsesHeader(for: destination)

        if animated, wasCollapsed != willCollapse,
           let coordinator = navigation.transitionCoordinator
        {
            if animateHeaderTransition(
                coordinator: coordinator,
                to: destination,
                enteringCustomHeader: !willCollapse,
                generation: generation,
            ) {
                return
            }
        }

        isTransitioningHeader = false
        commitHeaderState(for: destination)
        let wantsTransparent = (destination as? LLNavControllerAttachable)?.determineTransparentRequest() == true
        if !willCollapse, !wantsTransparent {
            blurBackgroundColor.alpha = 1
            scheduleBlurBackgroundFade()
        } else {
            blurBackgroundColor.alpha = 0
        }
        applyAppearance(for: destination, animated: animated && !wasCollapsed && !willCollapse)

        if animated, let coordinator = navigation.transitionCoordinator {
            // Reconcile immediately if an interactive swipe-back is cancelled;
            // UIKit does not invoke didShow for cancelled transitions.
            coordinator.notifyWhenInteractionChanges { [weak self] context in
                guard let self, self.transitionGeneration == generation, context.isCancelled else { return }
                let visible = context.viewController(forKey: .from)
                    ?? self.associatedNavigationController.topViewController
                guard let visible else { return }
                self.reconcileVisibleController(visible, animated: true)
            }
            coordinator.animate(alongsideTransition: nil) { [weak self] context in
                guard let self, self.transitionGeneration == generation else { return }
                let visible = context.viewController(forKey: context.isCancelled ? .from : .to)
                    ?? self.associatedNavigationController.topViewController
                guard let visible else { return }
                self.reconcileVisibleController(visible, animated: false)
            }
        }
    }

    func navigationController(_: UINavigationController, didShow destination: UIViewController, animated _: Bool) {
        guard !isTransitioningHeader else { return }
        reconcileVisibleController(destination, animated: false)
    }

    private func reconcileVisibleController(_ visible: UIViewController, animated: Bool) {
        let work = {
            self.applySafeAreaInset(for: visible)
            self.syncNativeNavigationBar(for: visible, animated: false)
            self.commitHeaderState(for: visible)
            self.applyAppearance(for: visible, animated: animated)
        }
        if animated {
            work()
        } else {
            UIView.performWithoutAnimation { work() }
        }
        if !rootHeaderCollapsed {
            scheduleBlurBackgroundFade()
        }
    }

    private func animateHeaderTransition(
        coordinator: UIViewControllerTransitionCoordinator,
        to destination: UIViewController,
        enteringCustomHeader: Bool,
        generation: UUID,
    ) -> Bool {
        let width = max(view.bounds.width, 1)
        let slideOffset: CGFloat = view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -width : width
        let reduceMotion = UIAccessibility.isReduceMotionEnabled

        if enteringCustomHeader {
            // Prepare the pushed screen's header synchronously before the first frame
            // so the incoming bar never flashes the root controller's title.
            commitHeaderState(for: destination)
            let wantsTransparent = (destination as? LLNavControllerAttachable)?.determineTransparentRequest() == true
            blurBackgroundColor.alpha = wantsTransparent ? 0 : 1
            UIView.performWithoutAnimation {
                applyAppearance(for: destination, animated: false)
                headerContainer.isHidden = false
                if reduceMotion {
                    headerContainer.transform = .identity
                    headerContainer.alpha = 0
                } else {
                    headerContainer.transform = CGAffineTransform(translationX: slideOffset, y: 0)
                    headerContainer.alpha = 1
                }
                view.layoutIfNeeded()
            }
        } else {
            // Keep the outgoing screen's chrome intact while it slides out over the
            // full-height collapsed root. Both views keep their own safe-area insets.
            UIView.performWithoutAnimation {
                headerContainer.isHidden = false
                headerContainer.transform = .identity
                headerContainer.alpha = 1
            }
        }

        isTransitioningHeader = true
        let registered = coordinator.animate(alongsideTransition: { [weak self] _ in
            guard let self else { return }
            if enteringCustomHeader {
                headerContainer.transform = .identity
                headerContainer.alpha = 1
            } else if reduceMotion {
                headerContainer.alpha = 0
            } else {
                headerContainer.transform = CGAffineTransform(translationX: slideOffset, y: 0)
            }
        }, completion: { [weak self] context in
            guard let self, self.transitionGeneration == generation else { return }
            isTransitioningHeader = false
            let visible = context.viewController(forKey: context.isCancelled ? .from : .to)
                ?? associatedNavigationController.topViewController
            UIView.performWithoutAnimation {
                self.headerContainer.transform = .identity
                self.headerContainer.alpha = 1
                if let visible {
                    self.applySafeAreaInset(for: visible)
                    self.syncNativeNavigationBar(for: visible, animated: false)
                    self.commitHeaderState(for: visible)
                    self.applyAppearance(for: visible, animated: false)
                }
            }
            if !rootHeaderCollapsed {
                scheduleBlurBackgroundFade()
            }
        })
        if !registered {
            isTransitioningHeader = false
            headerContainer.transform = .identity
            headerContainer.alpha = 1
        }
        return registered
    }

    private func usesNativeBar(for destination: UIViewController?) -> Bool {
        (destination as? LLNavControllerAttachable)?.usesNativeNavigationBar() == true
    }

    private func collapsesHeader(for destination: UIViewController?) -> Bool {
        if usesNativeBar(for: destination) { return true }
        return destination === viewControllers.first && (destination as? LLNavControllerAttachable)?.collapsesRootNavigationBar() == true
    }

    private func isScrollableRoot(_ destination: UIViewController?) -> Bool {
        destination === viewControllers.first && scrollHeaderHeight != nil
    }

    private func applySafeAreaInset(for destination: UIViewController) {
        let needsHeaderInset = !collapsesHeader(for: destination) && !isScrollableRoot(destination)
        let targetTop: CGFloat = needsHeaderInset ? headerContentInset : 0
        if abs(destination.additionalSafeAreaInsets.top - targetTop) > 0.1 {
            destination.additionalSafeAreaInsets.top = targetTop
        }
    }

    private func syncNativeNavigationBar(for destination: UIViewController?, animated: Bool) {
        let usesNativeBar = usesNativeBar(for: destination)
        nativeNavigationBarActive = usesNativeBar
        // Custom-header screens own their own back button; keep UIKit from showing a
        // duplicate/orphan native BackButton (e.g. on Duo's side rail) during push/pop.
        destination?.navigationItem.hidesBackButton = !usesNativeBar
        if usesNativeBar {
            // A native navigation bar hosts navigationItem.searchController even while
            // search is active; pushing a custom-bar screen hid it, so always restore it.
            if associatedNavigationController.isNavigationBarHidden {
                associatedNavigationController.setNavigationBarHidden(false, animated: animated)
                associatedNavigationController.navigationBar.setNeedsLayout()
                associatedNavigationController.view.setNeedsLayout()
            }
        } else if !associatedNavigationController.isNavigationBarHidden {
            associatedNavigationController.setNavigationBarHidden(true, animated: animated)
        }
    }

    private func commitHeaderState(for destination: UIViewController?) {
        let collapsed = collapsesHeader(for: destination)
        let scrolls = isScrollableRoot(destination)
        rootHeaderCollapsed = collapsed
        scrollHeaderActive = scrolls
        previousScrollPosition = nil
        setScrollHeaderOffset(0)
        headerContainer.isHidden = collapsed
        headerContainer.isUserInteractionEnabled = !collapsed
        dragableArea.isUserInteractionEnabled = !collapsed && !nativeNavigationBarActive
        if collapsed {
            blurBackgroundColor.alpha = 0
        }
    }

    private func scheduleBlurBackgroundFade() {
        guard blurBackgroundColor.alpha > 0 else { return }
        let generation = UUID()
        blurFadeGeneration = generation
        withMainActor(delay: 0.5) { [weak self] in
            guard let self, blurFadeGeneration == generation, !isTransitioningHeader, !rootHeaderCollapsed else { return }
            withUIKitAnimation { self.blurBackgroundColor.alpha = 0 }
        }
    }

    private func observeRootScrollView(_ scrollView: UIScrollView) {
        // Reserve the expanded header once. Scrolling only moves the overlay; the list's
        // viewport, scroll anchor and pull-to-refresh inset stay unchanged.
        let top = scrollView.adjustedContentInset.top
        let offset = scrollView.contentOffset
        let headerInset = titleLineHeight + 0.5 // Include the separator below the title.
        scrollView.contentInset.top += headerInset
        scrollView.verticalScrollIndicatorInsets.top += headerInset
        let y = offset.y + top - scrollView.adjustedContentInset.top
        scrollView.setContentOffset(CGPoint(x: offset.x, y: y), animated: false)

        scrollObservation = scrollView.observe(\.contentOffset, options: [.initial, .new]) { [weak self] scrollView, _ in
            self?.updateScrollHeader(for: scrollView)
        }
    }

    private func updateScrollHeader(for scrollView: UIScrollView) {
        guard scrollHeaderActive else { return }
        let top = -scrollView.adjustedContentInset.top
        let bottom = max(top, scrollView.contentSize.height + scrollView.adjustedContentInset.bottom - scrollView.bounds.height)
        let position = min(max(top, scrollView.contentOffset.y), bottom) - top
        defer { previousScrollPosition = position }

        if position <= 0.5 || UIAccessibility.isVoiceOverRunning {
            setScrollHeaderOffset(0)
        } else if (scrollView.isDragging || scrollView.isDecelerating), let previousScrollPosition {
            setScrollHeaderOffset(min(titleLineHeight, position, max(0, scrollHeaderOffset + position - previousScrollPosition)))
        } else if scrollHeaderOffset > position {
            setScrollHeaderOffset(position)
        }
    }

    private func setScrollHeaderOffset(_ offset: CGFloat) {
        guard let scrollHeaderHeight, scrollHeaderOffset != offset else { return }
        scrollHeaderOffset = offset
        scrollHeaderHeight.constant = titleLineHeight - offset
        let hidden = offset >= titleLineHeight
        separator.isHidden = hidden
        titleContainer.superview?.accessibilityElementsHidden = hidden
        titleContainer.superview?.isUserInteractionEnabled = !hidden
    }

    @objc private func voiceOverStatusChanged(_: Notification) {
        // Keep title-bar actions reachable when navigation is driven by VoiceOver.
        if UIAccessibility.isVoiceOverRunning { setScrollHeaderOffset(0) }
    }

    @objc func updateAppearances() {
        withMainActor { [weak self] in
            guard let self, !isTransitioningHeader else { return }
            guard let viewController = viewControllers.last else { return }
            applyAppearance(for: viewController, animated: true)
        }
    }

    weak var previousViewController: UIViewController?

    struct LayoutRequest: Equatable {
        var title: String
        var transparentTitle: Bool
        var transparentBackground: Bool
        var collapsed: Bool
        var accentColor: UIColor
        var backButtonWidth: CGFloat
        var titleInset: CGFloat

        static let defaultAppearance = LayoutRequest(
            title: "",
            transparentTitle: false,
            transparentBackground: false,
            collapsed: false,
            accentColor: .systemBlackAndWhite,
            backButtonWidth: 0,
            titleInset: 0,
        )
    }

    var currentLayoutRequest: LayoutRequest = .defaultAppearance

    private func applyAppearance(for viewController: UIViewController, animated: Bool) {
        assert(Thread.isMainThread)
        if let boundaryView = associatedNavigationController.view.subviews[safe: 0] {
            if boundaryView.clipsToBounds { boundaryView.clipsToBounds = false }
        }
        defer { previousViewController = viewController }

        var request = LayoutRequest.defaultAppearance
        request.title = viewController.title ?? ""
        request.collapsed = rootHeaderCollapsed
        let isPushed = viewController !== viewControllers.first
        request.backButtonWidth = isPushed ? 24 : 0
        request.titleInset = isPushed ? padding : 0

        if previousViewController !== viewController {
            rightView.removeSubviews()
            rightView.snp.updateConstraints { make in
                make.width.equalTo(0)
            }
        }

        if let attachable = viewController as? LLNavControllerAttachable {
            if previousViewController !== viewController,
               let view = attachable.createRightBarView(),
               let width = attachable.determineRightBarWidth()
            {
                rightView.removeSubviews()
                rightView.addSubview(view)
                view.snp.makeConstraints { make in
                    make.edges.equalToSuperview()
                }
                rightView.snp.updateConstraints { make in
                    make.width.equalTo(width)
                }
                UIView.performWithoutAnimation { view.layoutIfNeeded() }
            }

            request.transparentBackground = attachable.determineTransparentRequest()
            if let color = attachable.determineAccentColor() { request.accentColor = color }
            request.transparentTitle = !attachable.determineTitleShouldShow()
        }

        if !rootHeaderCollapsed {
            scheduleBlurBackgroundFade()
        }

        layout(request: request, animated: animated)
    }

    private func layout(request: LayoutRequest, animated: Bool) {
        assert(Thread.isMainThread)
        guard request != currentLayoutRequest else { return }
        currentLayoutRequest = request
        let apply = { [self] in
            titleLabel.text = request.title
            titleLabel.alpha = request.transparentTitle ? 0 : 1
            let hideBackground = request.transparentBackground || request.collapsed
            blurBackground.alpha = hideBackground ? 0 : 1
            if hideBackground { blurBackgroundColor.alpha = 0 }
            separator.alpha = hideBackground ? 0 : 1
            backButton.tintColor = request.accentColor
            titleLabel.textColor = request.accentColor
            backButton.isUserInteractionEnabled = request.backButtonWidth > 0
            backButton.isHidden = request.backButtonWidth <= 0
            backButton.alpha = request.backButtonWidth <= 0 ? 0 : 1
            backButton.snp.updateConstraints { make in
                make.width.equalTo(request.backButtonWidth)
            }
            titleLabel.snp.updateConstraints { make in
                make.left.equalTo(backButton.snp.right).offset(request.titleInset)
            }
            headerContainer.layoutIfNeeded()
        }
        if animated {
            UIView.performWithoutAnimation {
                headerContainer.layoutIfNeeded()
            }
            withUIKitAnimation { apply() }
        } else {
            UIView.performWithoutAnimation { apply() }
        }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === associatedNavigationController.interactivePopGestureRecognizer {
            return associatedNavigationController.viewControllers.count > 1 && !isTransitioningHeader
        }
        return true
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var didHandleEvent = false
        for press in presses {
            guard let key = press.key else { continue }
            if key.keyCode == .keyboardEscape {
                if associatedNavigationController.viewControllers.count > 1 {
                    didHandleEvent = true
                    associatedNavigationController.popViewController(animated: true)
                }
            }
        }
        if didHandleEvent == false {
            super.pressesBegan(presses, with: event)
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        #if targetEnvironment(macCatalyst)
            if !headerContainer.isHidden,
               dragableArea.isUserInteractionEnabled,
               let loc = touches.first?.location(in: dragableArea),
               dragableArea.bounds.contains(loc)
            {
                performMacCatalystWindowDrag()
            }
        #endif

        super.touchesBegan(touches, with: event)
    }
}

#if targetEnvironment(macCatalyst)
    extension UIResponder {
        func performMacCatalystWindowDrag() {
            guard let nsApp = (
                (NSClassFromString("NSApplication") as? NSObject.Type)?
                    .value(forKey: "sharedApplication") as? NSObject,
            ),
                let currentEvent = nsApp.value(forKey: "currentEvent") as? NSObject,
                let nsWindow = currentEvent.value(forKey: "window") as? NSObject
            else { return }
            nsWindow.perform(
                NSSelectorFromString("performWindowDragWithEvent:"),
                with: currentEvent,
            )
        }
    }

    final class MacWindowDragView: UIView {
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            performMacCatalystWindowDrag()
            super.touchesBegan(touches, with: event)
        }
    }
#endif
