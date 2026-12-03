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

    func createRightBarView() -> UIView?
    func determineRightBarWidth() -> CGFloat?
}

extension LLNavControllerAttachable {
    func determineTransparentRequest() -> Bool { false }
    func determineAccentColor() -> UIColor? { nil }
    func determineTitleShouldShow() -> Bool { true }
    func collapsesRootNavigationBar() -> Bool { false }
    func createRightBarView() -> UIView? { nil }
    func determineRightBarWidth() -> CGFloat? { nil }
}

// Only opt in list roots: pushed pages must keep their custom back button visible.
@MainActor
protocol LLNavScrollableRoot: AnyObject {
    var rootHeaderScrollView: UIScrollView { get }
}

class LLNavController: ViewController, UINavigationControllerDelegate {
    let associatedNavigationController: UINavigationController

    var timer: Timer?

    init(rootViewController: UIViewController) {
        associatedNavigationController = .init(rootViewController: rootViewController)
        #if !targetEnvironment(macCatalyst)
            if let boundaryView = associatedNavigationController.view.subviews[safe: 0] {
                boundaryView.clipsToBounds = false
            } else {
                assertionFailure()
            }
        #endif
        super.init(nibName: nil, bundle: nil)
        #if !targetEnvironment(macCatalyst)
            let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
                self?.updateAppearances()
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        #endif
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
    private var rootHeaderCollapsed = false
    private var defersEdgeToEdgeReturn = false
    private lazy var navigationTopBelowHeader = associatedNavigationController.view.topAnchor.constraint(equalTo: separator.bottomAnchor)
    private lazy var navigationTopAtSafeArea = associatedNavigationController.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor)
    private lazy var navigationTopAtEdge = associatedNavigationController.view.topAnchor.constraint(equalTo: view.topAnchor)
    private var scrollHeaderHeight: NSLayoutConstraint?
    private var scrollObservation: NSKeyValueObservation?
    private var scrollHeaderActive = false
    private var scrollHeaderOffset: CGFloat = 0
    private var previousScrollPosition: CGFloat?
    var padding = IH.preferredViewPadding()

    override func viewDidLoad() {
        super.viewDidLoad()

        platformSetup()
        view.clipsToBounds = true

        addChildViewController(associatedNavigationController, toContainerView: view)
        associatedNavigationController.delegate = self
        #if targetEnvironment(macCatalyst)
            associatedNavigationController.navigationBar.preferredBehavioralStyle = .pad
            associatedNavigationController.setNavigationBarHidden(true, animated: false)
            associatedNavigationController.view.snp.makeConstraints { make in
                make.top.equalTo(view.safeAreaLayoutGuide)
                make.left.right.bottom.equalToSuperview()
            }
        #else
            associatedNavigationController.navigationBar.isHidden = true
            installLegacyHeader()
        #endif
    }

    private func installLegacyHeader() {
        view.addSubview(blurBackgroundColor)
        view.addSubview(blurBackground)
        let scrollableRoot = viewControllers.first as? LLNavScrollableRoot
        let titleHost: UIView
        if scrollableRoot != nil {
            // Clip title controls at the safe-area edge without moving the status-area backdrop.
            let clipView = UIView()
            clipView.clipsToBounds = true
            view.addSubview(clipView)
            clipView.snp.makeConstraints { make in
                make.top.equalTo(view.safeAreaLayoutGuide)
                make.left.right.equalToSuperview()
            }
            let height = clipView.heightAnchor.constraint(equalToConstant: titleLineHeight)
            height.isActive = true
            scrollHeaderHeight = height
            titleHost = clipView
        } else {
            titleHost = view
        }
        titleHost.addSubview(titleContainer)
        titleHost.addSubview(rightView)
        view.addSubview(separator)
        view.addSubview(dragableArea)
        titleContainer.addSubview(titleLabel)
        titleContainer.addSubview(backButton)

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

        associatedNavigationController.view.clipsToBounds = false
        associatedNavigationController.view.snp.makeConstraints { make in
            make.left.right.bottom.equalToSuperview()
        }
        navigationTopBelowHeader.isActive = true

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
        updateHeaderGeometry(for: associatedNavigationController.topViewController, animated: false)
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
        #if !targetEnvironment(macCatalyst)
            layoutLegacyHeader()
        #endif
    }

    private func layoutLegacyHeader() {
        updateNavigationTop()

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
        #if targetEnvironment(macCatalyst)
            macNavigationTransitionInProgress = animated
            macToolbar?.refreshAvailability()
            // A cancelled interactive pop may not send didShow. Keep the committed page
            // and unlock the toolbar when the cancellation animation has finished.
            navigation.transitionCoordinator?.animate(alongsideTransition: nil) { [weak self] context in
                guard context.isCancelled, let self else { return }
                macNavigationTransitionInProgress = false
                macToolbar?.refreshAvailabilityAfterAppearance()
            }
        #else
            guard !defersEdgeToEdgeReturn else { return }
            if animated, animateEdgeToEdgeReturn(in: navigation, to: destination) { return }
            blurBackgroundColor.alpha = 1
            updateHeaderGeometry(for: destination, animated: animated)
            updateAppearances()
        #endif
    }

    func navigationController(_: UINavigationController, didShow destination: UIViewController, animated _: Bool) {
        #if targetEnvironment(macCatalyst)
            macShownPage = destination
            macNavigationTransitionInProgress = false
            macToolbar?.refresh()
        #else
            guard !defersEdgeToEdgeReturn else { return }
            updateHeaderGeometry(for: destination, animated: false)
            updateAppearances()
        #endif
    }

    #if targetEnvironment(macCatalyst)
        private var macShownPage: UIViewController?
        private(set) var macNavigationTransitionInProgress = false

        // Before the navigation delegate has displayed anything, only the root can be committed.
        var macCommittedPage: UIViewController? { macShownPage ?? viewControllers.first }

        var macToolbar: MacWindowToolbar? {
            guard let sidebar = (parent as? LLSplitController)?.parent as? SideBarController,
                  sidebar.activeNavigation === self else { return nil }
            return sidebar.macToolbar
        }

        func macPageTitleDidChange(_ page: UIViewController) {
            guard macCommittedPage === page else { return }
            macToolbar?.refresh()
        }

        override var keyCommands: [UIKeyCommand]? {
            guard viewControllers.count > 1 else { return super.keyCommands }
            let back = UIKeyCommand(input: "[", modifierFlags: .command, action: #selector(macKeyboardBack))
            back.discoverabilityTitle = NSLocalizedString("Go Back", comment: "Accessibility label for navigating back")
            return (super.keyCommands ?? []) + [back]
        }

        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            if action == #selector(macKeyboardBack) {
                return macToolbar?.canGoBack == true && !hasActiveTextInput(in: view)
            }
            return super.canPerformAction(action, withSender: sender)
        }

        private func hasActiveTextInput(in view: UIView) -> Bool {
            if view.isFirstResponder, view is any UITextInput { return true }
            return view.subviews.contains(where: hasActiveTextInput(in:))
        }

        @objc private func macKeyboardBack() {
            if !hasActiveTextInput(in: view) { macToolbar?.goBack() }
        }
    #endif

    private func animateEdgeToEdgeReturn(in navigation: UINavigationController, to destination: UIViewController) -> Bool {
        guard hasSideMountedSystemBars, !rootHeaderCollapsed, collapsesHeader(for: destination),
              let coordinator = navigation.transitionCoordinator,
              coordinator.viewController(forKey: .to) === destination
        else { return false }

        // Keep the pushed header's layout (and thus the embedded nav's frame) until UIKit
        // is done with its old-height transition content. Only fade the chrome alongside the pop.
        let chrome: [UIView] = [titleContainer, rightView, blurBackground, blurBackgroundColor, separator]
        let initialAlphas = chrome.map(\.alpha)
        defersEdgeToEdgeReturn = true
        let registered = coordinator.animateAlongsideTransition(in: view, animation: { _ in
            chrome.forEach { $0.alpha = 0 }
        }, completion: { [weak self] context in
            guard let self, defersEdgeToEdgeReturn else { return }
            defersEdgeToEdgeReturn = false
            let visible = context.viewController(forKey: context.isCancelled ? .from : .to)
            UIView.performWithoutAnimation {
                self.updateHeaderGeometry(for: visible ?? self.associatedNavigationController.topViewController, animated: false)
                if context.isCancelled {
                    for (view, alpha) in zip(chrome, initialAlphas) { view.alpha = alpha }
                } else {
                    // The backdrop and separator have already faded out. Hide the controls
                    // before restoring their container opacity for the next push.
                    self.blurBackgroundColor.isHidden = true
                    self.titleContainer.isHidden = true
                    self.rightView.isHidden = true
                    self.titleContainer.alpha = 1
                    self.rightView.alpha = 1
                }
            }
            updateAppearances()
        })
        if !registered { defersEdgeToEdgeReturn = false }
        return registered
    }

    private func collapsesHeader(for destination: UIViewController?) -> Bool {
        destination === viewControllers.first && (destination as? LLNavControllerAttachable)?.collapsesRootNavigationBar() == true
    }

    private func updateHeaderGeometry(for destination: UIViewController?, animated: Bool) {
        let collapsed = collapsesHeader(for: destination)
        let scrolls = destination === viewControllers.first && scrollHeaderHeight != nil
        guard rootHeaderCollapsed != collapsed || scrollHeaderActive != scrolls else { return }
        rootHeaderCollapsed = collapsed
        scrollHeaderActive = scrolls
        previousScrollPosition = nil
        setScrollHeaderOffset(0)
        // Keep hidden root chrome out of the first frame, before the appearance update runs.
        titleContainer.isHidden = collapsed
        rightView.isHidden = collapsed
        blurBackground.isHidden = collapsed
        blurBackgroundColor.isHidden = collapsed
        separator.isHidden = collapsed
        titleContainer.snp.updateConstraints { make in
            make.height.equalTo(collapsed ? 0 : titleLineHeight)
        }
        updateNavigationTop()
        if animated, let coordinator = associatedNavigationController.transitionCoordinator,
           coordinator.animate(alongsideTransition: { [weak self] _ in self?.view.layoutIfNeeded() }, completion: nil) {
            return
        }
        view.layoutIfNeeded()
    }

    private var hasSideMountedSystemBars: Bool {
        if #available(iOS 27.1, *) {
            return traitCollection.userInterfaceIdiom == .phone && traitCollection.verticalBarEdge != .unspecified
        }
        return false
    }

    private func updateNavigationTop() {
        // On Duo with side-mounted system bars, a hidden root header should not still consume the top safe area.
        let extendsToTop = rootHeaderCollapsed && hasSideMountedSystemBars
        let top = if extendsToTop {
            navigationTopAtEdge
        } else if rootHeaderCollapsed || scrollHeaderActive {
            navigationTopAtSafeArea
        } else {
            navigationTopBelowHeader
        }
        guard !top.isActive else { return }
        NSLayoutConstraint.deactivate([navigationTopBelowHeader, navigationTopAtEdge, navigationTopAtSafeArea])
        top.isActive = true
        dragableArea.isUserInteractionEnabled = !extendsToTop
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

    private let queue = DispatchQueue(label: "wiki.qaq.\(#file).updateAppearances")

    @objc func updateAppearances() {
        queue.async { self._updateAppearances() }
    }

    weak var previousViewController: UIViewController?

    struct LayoutRequest: Equatable {
        var title: String
        var transparentTitle: Bool
        var transparentBackground: Bool
        var accentColor: UIColor
        var backButtonWidth: CGFloat
        var titleInset: CGFloat

        static let defaultAppearance = LayoutRequest(
            title: "",
            transparentTitle: false,
            transparentBackground: false,
            accentColor: .systemBlackAndWhite,
            backButtonWidth: 0,
            titleInset: 0,
        )
    }

    var currentLayoutRequest: LayoutRequest = .defaultAppearance

    private func _updateAppearances() {
        assert(!Thread.isMainThread)
        let sem = DispatchSemaphore(value: 0)
        withMainActor { [self] in
            // The stack may already report the incoming root during an interactive pop.
            guard !defersEdgeToEdgeReturn else {
                sem.signal()
                return
            }
            if let boundaryView = associatedNavigationController.view.subviews[safe: 0] {
                if boundaryView.clipsToBounds { boundaryView.clipsToBounds = false }
            }

            guard let viewController = viewControllers.last else {
                assertionFailure()
                return
            }
            defer { previousViewController = viewController }

            // TODO: change padding based on NavController's width
            // padding = IH.preferredViewPadding(usingWidth: view.bounds.width)

            var request = LayoutRequest.defaultAppearance
            request.title = viewController.title ?? ""
            request.backButtonWidth = viewControllers.count > 1 ? 24 : 0
            request.titleInset = viewControllers.count > 1 ? padding : 0

            if previousViewController != viewController {
                rightView.removeSubviews()
            }

            if let attachable = viewController as? LLNavControllerAttachable {
                if previousViewController != viewController,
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

            if blurBackgroundColor.alpha > 0 {
                withMainActor(delay: 0.5) { [weak self] in
                    guard let self, !defersEdgeToEdgeReturn else { return }
                    withUIKitAnimation { self.blurBackgroundColor.alpha = 0 }
                }
            }

            layout(request: request) { sem.signal() }
        }
        sem.wait()
    }

    private func layout(request: LayoutRequest, completion: @escaping () -> Void) {
        assert(Thread.isMainThread)
        if request == currentLayoutRequest {
            completion()
            return
        }
        currentLayoutRequest = request
        UIView.performWithoutAnimation {
            view.layoutIfNeeded()
        }
        withUIKitAnimation { [self] in
            titleLabel.text = request.title
            titleLabel.alpha = request.transparentTitle ? 0 : 1
            let hideBackground = request.transparentBackground || rootHeaderCollapsed
            blurBackground.alpha = hideBackground ? 0 : 1
            blurBackgroundColor.isHidden = rootHeaderCollapsed
            separator.alpha = hideBackground ? 0 : 1
            titleContainer.isHidden = rootHeaderCollapsed
            rightView.isHidden = rootHeaderCollapsed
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
            view.layoutIfNeeded()
        } completion: { completion() }
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var didHandleEvent = false
        for press in presses {
            guard let key = press.key else { continue }
            if key.keyCode == .keyboardEscape {
                #if targetEnvironment(macCatalyst)
                    if let macToolbar, macToolbar.canGoBack, !hasActiveTextInput(in: view) {
                        didHandleEvent = true
                        macToolbar.goBack()
                    }
                #else
                    if associatedNavigationController.viewControllers.count > 1 {
                        didHandleEvent = true
                        associatedNavigationController.popViewController(animated: true)
                    }
                #endif
            }
        }
        if didHandleEvent == false {
            super.pressesBegan(presses, with: event)
        }
    }
}
