//
//  TabBarController.swift
//  mTale
//
//  Created by Lakr Aream on 2022/3/30.
//

import Combine
import Source
import UIKit

class TabBarController: UITabBarController, UITabBarControllerDelegate {
    weak var source: Source? = Account.shared.source
    var cancellable: Set<AnyCancellable> = []

    private static let searchIndex = 1
    private static let notificationIndex = 3

    var activeSearch: SearchController? {
        (selectedViewController as? UINavigationController)?.topViewController as? SearchController
    }

    func restoreSearch(_ snapshot: SearchController.Snapshot) {
        loadViewIfNeeded()
        guard let nav = viewControllers?[safe: Self.searchIndex] as? UINavigationController,
              let search = nav.viewControllers.first as? SearchController
        else { return }
        search.restore(snapshot)
        nav.popToRootViewController(animated: false)
        selectedIndex = Self.searchIndex
        previousSelection = Self.searchIndex
    }

    private var previousSelection = 0

    init() {
        super.init(nibName: nil, bundle: nil)
        tabBar.tintColor = .accent
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        delegate = self
        // Keep five actual destinations so UIKit doesn't replace the last two with More.
        // Settings is still the same sheet, opened from the Profile navigation bar.
        let profile = CurrentUserViewController()
        let settingsTitle = NSLocalizedString("Settings", comment: "Navigation title for the Settings screen")
        let settings = UIBarButtonItem(
            image: .fluent(.settings_filled),
            style: .plain,
            target: self,
            action: #selector(showSettings),
        )
        settings.title = settingsTitle
        settings.accessibilityLabel = settingsTitle
        settings.accessibilityIdentifier = "navigation.settings"
        profile.navigationItem.rightBarButtonItem = settings

        let favorites = Self.createTabPage(
            withImage: UIImage.fluent(.bookmark_filled),
            accessibilityLabel: String(localized: "Favorites"),
            withController: BookmarkController(),
        )
        favorites.tabBarItem.accessibilityIdentifier = "navigation.favorites"
        viewControllers = [
            // idx: 0
            Self.createTabPage(
                withImage: UIImage.fluent(.home_filled),
                accessibilityLabel: NSLocalizedString("Timeline", comment: "Navigation title for the Timeline screen"),
                withController: SmallTimelineController(),
            ),
            // idx: 1
            Self.createTabPage(
                withImage: UIImage.fluent(.search_filled),
                accessibilityLabel: NSLocalizedString("Discover", comment: "Navigation title for the Discover screen"),
                withController: DiscoverSearchController(),
            ),
            // idx: 2
            Self.createTabPage(
                withImage: UIImage.fluent(.person_filled),
                accessibilityLabel: String(localized: "Profile"),
                withController: profile,
            ),
            // idx: 3
            Self.createTabPage(
                withImage: UIImage.fluent(.alert_filled),
                accessibilityLabel: NSLocalizedString("Notifications", comment: "Navigation title for the Notifications screen"),
                withController: SmallNotificationController(),
            ),
            // idx: 4
            favorites,
        ]

        source?.notifications.$badgeCount
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] output in
                guard let self else { return }
                let tabItem = viewControllers?[safe: Self.notificationIndex]?.tabBarItem
                tabItem?.badgeColor = .systemPink
                tabItem?.badgeValue = output > 0 ? String(output) : nil
            }
            .store(in: &cancellable)
    }

    @objc private func showSettings() {
        SettingController.show(from: self)
    }

    func tabBarController(_: UITabBarController, didSelect viewController: UIViewController) {
        guard let index = viewControllers?.firstIndex(where: { $0 === viewController }) else { return }
        let reselected = index == previousSelection
        previousSelection = index
        guard reselected else {
            HapticGenerator.make(.light)
            return
        }

        guard let controller = (viewController as? UINavigationController)?.topViewController else { return }
        if let timeline = controller as? TimelineController {
            timeline.scrollSelectedFeedToTop()
            return
        }
        if let search = controller as? SearchController {
            search.scrollToTop()
            return
        }
        if let favorites = controller as? BookmarkController {
            let table = favorites.tableView
            table.setContentOffset(.init(x: 0, y: -table.adjustedContentInset.top), animated: true)
            return
        }
        // Keep the existing scroll-to-top offset below the navigation title.
        if let scrollView = controller.view as? UIScrollView {
            scrollView.setContentOffset(.init(x: 0, y: -topBarHeight - 50), animated: true)
        } else if let scrollView = controller.view.subviews.first as? UIScrollView {
            let tableView = scrollView as? UITableView
            tableView?.beginUpdates()
            scrollView.setContentOffset(.init(x: 0, y: -topBarHeight - 50), animated: true)
            tableView?.endUpdates()
        }
    }

    private static func createTabPage(
        withImage icon: UIImage,
        accessibilityLabel: String,
        withController controller: UIViewController,
    ) -> UIViewController {
        let navigator = NoTitleNavController(rootViewController: controller)
        navigator.platformSetup()
        navigator.navigationBar.prefersLargeTitles = false
        navigator.tabBarItem = .init(
            title: "",
            image: icon,
            tag: (controller.title ?? UUID().uuidString).hashValue,
        )
        navigator.tabBarItem.accessibilityLabel = accessibilityLabel
        return navigator
    }
}

private class NoTitleNavController: UINavigationController, UINavigationControllerDelegate {
    private var isUpdatingBars = false

    override func viewDidLoad() {
        super.viewDidLoad()
        delegate = self
        if #available(iOS 27.1, *) {
            registerForTraitChanges(UITraitCollection.systemTraitsAffectingVerticalBarEdge) { (self: Self, _) in
                self.view.setNeedsLayout()
            }
        }
        updateBars(for: topViewController, animated: false)
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        // Resolve again after attachment or when a new pose changes the edge.
        updateBars(for: topViewController, animated: false)
    }

    func navigationController(_: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        updateBars(for: viewController, animated: animated)
    }

    func navigationController(_: UINavigationController, didShow viewController: UIViewController, animated _: Bool) {
        // Reconcile the bars with the visible screen after an interactive pop.
        updateBars(for: viewController, animated: false)
    }

    private func updateBars(for viewController: UIViewController?, animated: Bool) {
        guard !isUpdatingBars else { return }
        isUpdatingBars = true
        defer { isUpdatingBars = false }

        let timeline = viewController as? SmallTimelineController
        let usesToolbar: Bool
        if #available(iOS 27.1, *) {
            usesToolbar = timeline != nil && traitCollection.verticalBarEdge != .unspecified
        } else {
            usesToolbar = false
        }
        timeline?.updateComposePlacement(usesToolbar: usesToolbar)

        if usesToolbar {
            if !isNavigationBarHidden { setNavigationBarHidden(true, animated: animated) }
            if isToolbarHidden { setToolbarHidden(false, animated: animated) }
        } else {
            if !isToolbarHidden { setToolbarHidden(true, animated: animated) }
            let isSearchRoot = viewController is SearchController && viewController === viewControllers.first
            if isNavigationBarHidden != isSearchRoot { setNavigationBarHidden(isSearchRoot, animated: animated) }
        }
    }

    override var title: String? {
        set {}
        get { nil }
    }
}
