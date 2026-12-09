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
        // Settings is a root action on each tab rather than a destination of its own.
        let timeline = SmallTimelineController()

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
                withController: timeline,
                supplementaryItems: [timeline.composeItem],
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
                withController: CurrentUserViewController(),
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
        supplementaryItems: [UIBarButtonItem] = [],
    ) -> UIViewController {
        let navigator = CompactRootNavigationController(rootViewController: controller)
        if !supplementaryItems.isEmpty {
            navigator.setRootSupplementaryItems(supplementaryItems, for: controller)
        }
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

final class CompactRootNavigationController: UINavigationController, UINavigationControllerDelegate {
    private var isUpdatingBars = false
    private var rootSupplementaryItems: [UIBarButtonItem] = []

    private lazy var settingsItem: UIBarButtonItem = {
        let title = NSLocalizedString("Settings", comment: "Navigation title for the Settings screen")
        let item = UIBarButtonItem(
            image: .fluent(.settings_filled),
            style: .plain,
            target: self,
            action: #selector(showSettings),
        )
        item.title = title
        item.accessibilityLabel = title
        item.accessibilityIdentifier = "navigation.settings"
        return item
    }()

    @objc private func showSettings() {
        SettingController.show(from: self)
    }

    // Roots can update their own actions or loading state without replacing Settings.
    func setRootSupplementaryItems(_ items: [UIBarButtonItem], for controller: UIViewController) {
        guard controller === viewControllers.first else { return }
        rootSupplementaryItems = items
        if isViewLoaded, controller === topViewController {
            updateRootItems(on: controller, usesToolbar: usesSideToolbar)
        }
    }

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

        let isRoot = viewController != nil && viewController === viewControllers.first
        let usesToolbar = isRoot && usesSideToolbar
        if isRoot, let viewController {
            updateRootItems(on: viewController, usesToolbar: usesToolbar)
        }

        let searchController = viewController?.navigationItem.searchController
        let searchOwnsNavBar = searchController.map {
            $0.isActive || $0.isBeingPresented || $0.isBeingDismissed
        } ?? false
        let needsSearchBar = searchController != nil

        // Search previously hid its empty root bar. On horizontal layouts its bar now
        // carries Settings and the native search bar; on Duo the side toolbar carries
        // Settings while Search keeps its navigation bar visible for the search bar.
        // Pushed screens always get their navigation bar (including the back button).
        if usesToolbar {
            if isToolbarHidden { setToolbarHidden(false, animated: animated) }
            if !searchOwnsNavBar {
                let hideNav = !needsSearchBar
                if isNavigationBarHidden != hideNav { setNavigationBarHidden(hideNav, animated: animated) }
            }
        } else {
            if !isToolbarHidden { setToolbarHidden(true, animated: animated) }
            if !searchOwnsNavBar, isNavigationBarHidden {
                setNavigationBarHidden(false, animated: animated)
            }
        }
    }

    private var usesSideToolbar: Bool {
        if #available(iOS 27.1, *) {
            return traitCollection.verticalBarEdge != .unspecified
        }
        return false
    }

    private func updateRootItems(on root: UIViewController, usesToolbar: Bool) {
        let items = [settingsItem] + rootSupplementaryItems
        if usesToolbar {
            if root.navigationItem.rightBarButtonItems != nil { root.navigationItem.rightBarButtonItems = nil }
            if root.toolbarItems != items { root.toolbarItems = items }
        } else {
            if root.toolbarItems != nil { root.toolbarItems = nil }
            if root.navigationItem.rightBarButtonItems != items { root.navigationItem.rightBarButtonItems = items }
        }
    }

    override var title: String? {
        set {}
        get { nil }
    }
}
