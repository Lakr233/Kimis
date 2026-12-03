//
//  RootController.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/14.
//

import Combine
import UIKit

private struct SetupElement {
    let controller: () -> (UIViewController)
    let condition: () -> (Bool)
}

private let setupControllers: [SetupElement] = [
    .init(controller: {
        IntroductionController()
    }, condition: {
        !AppConfig.current.introductionCompleted
    }),
    .init(controller: {
        LoginController()
    }, condition: {
        Account.shared.loginRequested
    }),
]

class RootController: ViewController {
    init() {
        super.init(nibName: nil, bundle: nil)
        let needsSetup = !AppConfig.current.introductionCompleted || Account.shared.loginRequested
        Account.shared.$source
            // viewDidLoad already installs the current account. Replacing that
            // controller on the initial publisher value flashes Loading again.
            // Keep the delayed setup presentation check for onboarding/login.
            .dropFirst(needsSetup ? 0 : 1)
            .receive(on: DispatchQueue.main)
            .map { [weak self] value in
                self?.controller = LoadingController()
                self?.smallController = nil
                self?.largeController = nil
                return value
            }
            .debounce(for: .seconds(0.1), scheduler: DispatchQueue.global())
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { [weak self] in
                    self?.buildContentController(forceReload: true)
                    self?.presentSetupControllersIfNeeded()
                }
            }
            .store(in: &cancellable)
    }

    #if targetEnvironment(macCatalyst)
        weak var macToolbar: MacWindowToolbar?
    #endif

    private var _controller: UIViewController?

    var controller: UIViewController? {
        set {
            if let _controller {
                _controller.willMove(toParent: nil)
                _controller.view.removeFromSuperview()
                _controller.removeFromParent()
            }
            _controller = nil
            if let newValue {
                _controller = newValue
                addChildViewController(newValue, toContainerView: view)
            }
            controller?.view.setNeedsLayout()
            view.setNeedsLayout()
            #if targetEnvironment(macCatalyst)
                macToolbar?.refresh()
            #endif
        }
        get { _controller }
    }

    @objc private func switchedAccount() {
        withMainActor {
            self.controller = nil
            self.buildContentController(forceReload: true)
            self.presentSetupControllersIfNeeded()
        }
    }

    var currentSize: CGSize = .init(width: 0, height: 0)
    var previousLayoutSize: CGSize = .init()

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        #if targetEnvironment(macCatalyst)
            // Keep every page (including full-width banners) below the window chrome.
            let top = view.safeAreaInsets.top
            var contentFrame = view.bounds
            contentFrame.origin.y += top
            contentFrame.size.height = max(0, contentFrame.height - top)
            controller?.view.frame = contentFrame
        #else
            controller?.view.frame = view.bounds
        #endif
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        buildContentController()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        controller = LoadingController()
        buildContentController()
        presentSetupControllersIfNeeded()
    }

    #if targetEnvironment(macCatalyst)
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            macToolbar?.refreshAvailabilityAfterAppearance()
        }
    #endif

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var didHandleEvent = false
        for press in presses {
            guard let key = press.key else { continue }
            if key.keyCode == .keyboardN, key.modifierFlags.contains(.command) {
                #if targetEnvironment(macCatalyst)
                    macToolbar?.compose()
                #else
                    ControllerRouting.pushing(tag: .post, referencer: view)
                #endif
                didHandleEvent = true
            }
        }
        if didHandleEvent == false {
            super.pressesBegan(presses, with: event)
        }
    }

    var previousHorizontalSizeClass: UIUserInterfaceSizeClass = .unspecified
    var previousVerticalSizeClass: UIUserInterfaceSizeClass = .unspecified

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.horizontalSizeClass != traitCollection.horizontalSizeClass
            || previousTraitCollection?.verticalSizeClass != traitCollection.verticalSizeClass
        {
            view.setNeedsLayout()
        }
    }

    func buildContentController(forceReload: Bool = false) {
        assert(Thread.isMainThread)
        let horizontalSizeClass = traitCollection.horizontalSizeClass
        let verticalSizeClass = traitCollection.verticalSizeClass
        if !forceReload,
           previousLayoutSize == view.frame.size,
           previousHorizontalSizeClass == horizontalSizeClass,
           previousVerticalSizeClass == verticalSizeClass
        { return }
        print("[UI] layout size changed from \(previousLayoutSize) to \(view.frame.size)")
        previousLayoutSize = view.frame.size
        previousHorizontalSizeClass = horizontalSizeClass
        previousVerticalSizeClass = verticalSizeClass
        loadController()
    }

    private var largeController: SideBarController?
    private var smallController: TabBarController?

    /*
     Layout Size may change when enter background on iPads
     providing misleading info that will lose user focus

     [UI] layout size changed from (834.0, 1194.0) to (592.0, 834.0)
     [UI] using status bar height 0.0
     /Users/qaq/Documents/GitLab/Kimis/Kimis/Interface/Main/SideBarController.swift deinit
     [UI] layout size changed from (592.0, 834.0) to (1194.0, 834.0)
     */

    func loadController() {
        if Account.shared.source == nil {
            #if targetEnvironment(macCatalyst)
                guard !(controller is LoadingController) else { return }
            #endif
            controller = LoadingController()
            return
        }
        if shouldUseLargeUI() {
            guard !(controller is SideBarController) else { return }
            let oldSearch = (controller as? TabBarController)?.activeSearch
            let snapshot = oldSearch?.makeSnapshot()
            oldSearch?.suspendSearch()
            let large = largeController ?? SideBarController()
            largeController = large
            if let snapshot { large.restoreSearch(snapshot) }
            controller = large
        } else {
            guard !(controller is TabBarController) else { return }
            let oldSearch = (controller as? SideBarController)?.activeSearch
            let snapshot = oldSearch?.makeSnapshot()
            oldSearch?.suspendSearch()
            let small = smallController ?? TabBarController()
            smallController = small
            if let snapshot { small.restoreSearch(snapshot) }
            controller = small
        }
    }

    func shouldUseLargeUI() -> Bool {
        #if targetEnvironment(macCatalyst)
            return true
        #else
            let currentIdiom = traitCollection.userInterfaceIdiom
            // regular in both directions: iPhone Duo inner display, but not a large iPhone in landscape
            let hasRegularSize = traitCollection.horizontalSizeClass == .regular
                && traitCollection.verticalSizeClass == .regular
            if #available(iOS 14.0, *) {
                if !(currentIdiom == .pad || currentIdiom == .mac || hasRegularSize) {
                    return false
                }
            } else {
                if !(currentIdiom == .pad || hasRegularSize) {
                    return false
                }
            }
            if !(view.frame.width > 600 && view.frame.height > 400) {
                return false
            }
            return true
        #endif
    }

    func presentSetupControllersIfNeeded() {
        if presentedViewController != nil { return }

        var targetController: UIViewController?
        search: for element in setupControllers {
            if element.condition() {
                targetController = element.controller()
                break search
            }
        }
        guard let controller = targetController else {
            return
        }
        #if targetEnvironment(macCatalyst)
            controller.prepareModalSheet(style: .fullScreen)
        #else
            controller.prepareModalSheet()
        #endif
        present(controller, animated: true)
        #if targetEnvironment(macCatalyst)
            macToolbar?.refreshAvailabilityAfterAppearance()
        #endif
        monitorOverViewController(target: controller) {
            self.presentSetupControllersIfNeeded()
        }
    }

    func monitorOverViewController(target: UIViewController, onDismiss: @escaping () -> Void) {
        DispatchQueue.global().async {
            var continueWait = true
            while continueWait {
                usleep(100_000)
                let sem = DispatchSemaphore(value: 0)
                withMainActor {
                    continueWait = target.isVisible || target.isBeingPresented || target.isBeingDismissed
                    sem.signal()
                }
                sem.wait()
            }
            withMainActor { onDismiss() }
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
