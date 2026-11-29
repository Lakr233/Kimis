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

    private let settingsItemController = UIViewController()
    private var previousSelection = 0
    private var closedDuoRail: ClosedDuoRail?
    private var wantsClosedDuoRail = false
    private var railOcclusions: [CGRect] = []
    private var notificationCount = 0
    private(set) var isUsingClosedDuoRail = false

    override var selectedIndex: Int {
        didSet {
            if isUsingClosedDuoRail, oldValue != selectedIndex { viewIfLoaded?.setNeedsLayout() }
        }
    }

    override var selectedViewController: UIViewController? {
        didSet {
            if isUsingClosedDuoRail, oldValue !== selectedViewController { viewIfLoaded?.setNeedsLayout() }
        }
    }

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
        // Keep the gear in the native tab bar, but handle it as an action, not a destination.
        settingsItemController.tabBarItem = UITabBarItem(
            title: "",
            image: .fluent(.settings_filled),
            tag: 4,
        )
        settingsItemController.tabBarItem.accessibilityLabel = NSLocalizedString("Settings", comment: "Navigation title for the Settings screen")
        viewControllers = [
            // idx: 0
            Self.createTabPage(
                withImage: UIImage.fluent(.home_filled),
                withController: SmallTimelineController(),
            ),
            // idx: 1
            Self.createTabPage(
                withImage: UIImage.fluent(.search_filled),
                withController: DiscoverSearchController(),
            ),
            // idx: 2
            Self.createTabPage(
                withImage: UIImage.fluent(.person_filled),
                withController: CurrentUserViewController(),
            ),
            // idx: 3
            Self.createTabPage(
                withImage: UIImage.fluent(.alert_filled),
                withController: SmallNotificationController(),
            ),
            // idx: 4
            settingsItemController,
        ]

        source?.notifications.$badgeCount
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] output in
                guard let self else { return }
                notificationCount = output
                closedDuoRail?.setUnreadCount(output)
                let tabItem = viewControllers?[safe: ClosedDuoRail.notificationIndex]?.tabBarItem
                tabItem?.badgeColor = .systemPink
                tabItem?.badgeValue = output > 0 ? String(output) : nil
            }
            .store(in: &cancellable)
    }

    @available(iOS 27.1, *)
    func setClosedDuoRailEnabled(_ enabled: Bool) {
        guard wantsClosedDuoRail != enabled else { return }
        wantsClosedDuoRail = enabled
        if enabled, closedDuoRail == nil {
            let rail = ClosedDuoRail(items: viewControllers?.map { $0.tabBarItem } ?? [])
            rail.setUnreadCount(notificationCount)
            rail.onSelect = { [weak self] index, button in
                self?.selectFromClosedDuoRail(at: index, button: button)
            }
            rail.isHidden = true
            view.addSubview(rail)
            closedDuoRail = rail
        }
        if !enabled { applyClosedDuoRail(false) }
        view.setNeedsUpdateConstraints()
        view.setNeedsLayout()
    }

    @available(iOS 27.1, *)
    private func applyClosedDuoRail(_ active: Bool) {
        guard isUsingClosedDuoRail != active else { return }
        isUsingClosedDuoRail = active
        setTabBarHidden(active, animated: false)
        closedDuoRail?.isHidden = !active
        if !active { additionalSafeAreaInsets.right = 0 }
    }

    override func updateViewConstraints() {
        if #available(iOS 27.1, *), wantsClosedDuoRail {
            let occlusions = view.reservedRegions(kind: .occlusion).map(\.frame)
            if railOcclusions != occlusions {
                railOcclusions = occlusions
                view.setNeedsLayout()
            }
        }
        super.updateViewConstraints()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        if wantsClosedDuoRail { view.setNeedsLayout() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let navigation = selectedViewController as? UINavigationController
        let timeline = navigation?.topViewController as? SmallTimelineController
        defer { timeline?.layoutPostButton() }
        guard #available(iOS 27.1, *), wantsClosedDuoRail, let rail = closedDuoRail, let window = view.window else { return }

        // The right safe-area inset reserves the system's vertical chrome for
        // content. Place our rail in that column, under the hardware regions.
        let safeFrame = view.bounds.intersection(view.convert(window.safeAreaLayoutGuide.layoutFrame, from: window))
        let railArea = CGRect(x: safeFrame.minX, y: safeFrame.minY,
                              width: view.bounds.maxX - safeFrame.minX, height: safeFrame.height)
        let frame = rail.placement(in: railArea, avoiding: railOcclusions)
        applyClosedDuoRail(!frame.isEmpty)
        guard !frame.isEmpty else { return }
        rail.frame = frame
        rail.updateSelection(selectedIndex, showsCompose: timeline != nil)
        if view.subviews.last !== rail { view.bringSubviewToFront(rail) }

        // Keep the pager/header and other tabs' content left of both controls.
        // UIKit may still reserve some of this width for hardware or vertical bars.
        let systemRightInset = view.safeAreaInsets.right - additionalSafeAreaInsets.right
        let needed = max(0, view.bounds.maxX - frame.minX + 7 - systemRightInset)
        if additionalSafeAreaInsets.right != needed { additionalSafeAreaInsets.right = needed }
    }

    private func selectFromClosedDuoRail(at index: Int, button: UIButton) {
        guard isUsingClosedDuoRail, let target = viewControllers?[safe: index] else { return }
        let reselected = selectedViewController === target
        if !reselected {
            guard delegate?.tabBarController?(self, shouldSelect: target) != false else { return }
            selectedViewController = target
            delegate?.tabBarController?(self, didSelect: target)
        }
        closedDuoRail?.updateSelection(
            selectedIndex,
            showsCompose: (selectedViewController as? UINavigationController)?.topViewController is SmallTimelineController,
        )
        handleTabSelection(at: index, reselected: reselected, animationView: button)
    }

    // Preserve the existing native Compose placement for non-closed poses.
    func nativeRightTabRailFrame() -> CGRect? {
        guard !isUsingClosedDuoRail, #available(iOS 27.1, *),
              traitCollection.userInterfaceIdiom == .phone,
              traitCollection.horizontalSizeClass == .compact,
              let window = view.window
        else { return nil }

        func isRightRail(_ frame: CGRect) -> Bool {
            !frame.isEmpty && frame.height > frame.width
                && frame.midX > view.bounds.midX && frame.maxX <= view.bounds.maxX
        }

        // When UIKit hosts the tabs in the shared vertical bar, the UITabBar itself
        // may not describe the visible pill. Use the same tab-item views as the tap animation.
        let itemFrames = tabBar.items?.compactMap { item -> CGRect? in
            guard let itemView = item.value(forKey: "_view") as? UIView,
                  itemView.window === window, !itemView.isHidden, !itemView.bounds.isEmpty
            else { return nil }
            return itemView.convert(itemView.bounds, to: view)
        } ?? []
        let itemRail = itemFrames.reduce(CGRect.null) { $0.union($1) }
        if itemFrames.count > 1, isRightRail(itemRail) {
            return itemRail
        }

        let barFrame = tabBar.convert(tabBar.bounds, to: view)
        return tabBar.window === window && !tabBar.isHidden && isRightRail(barFrame) ? barFrame : nil
    }

    func tabBarController(_: UITabBarController, shouldSelect viewController: UIViewController) -> Bool {
        guard viewController === settingsItemController else { return true }
        SettingController.show(from: self)
        return false
    }

    override func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) {
        // The selection delegate also handles the Duo rail's gear tap.
        guard item !== settingsItemController.tabBarItem else { return }
        guard let index = tabBar.items?.firstIndex(of: item) else {
            #if DEBUG
                fatalError("malformed application view tree")
            #else
                return
            #endif
        }
        let reselected = index == previousSelection
        // Keep the existing native tab tap animation; custom layout never reads this view.
        let animationView = reselected ? nil : item.value(forKey: "_view") as? UIView
        handleTabSelection(at: index, reselected: reselected, animationView: animationView)
    }

    private func handleTabSelection(at index: Int, reselected: Bool, animationView: UIView?) {
        previousSelection = index
        if !reselected {
            if let animationView { shineTabButton(from: animationView) }
        } else {
            // scroll to top, has bug
            guard let controller = (viewControllers?[safe: index] as? UINavigationController)?
                .viewControllers
                .last
            else {
                return
            }
            if let timeline = controller as? TimelineController {
                timeline.scrollSelectedFeedToTop()
                return
            }
            // there is a bug, hiding stuff under the navigation title
            if let scrollView = controller.view as? UIScrollView {
                scrollView.setContentOffset(.init(x: 0, y: -topBarHeight - 50), animated: true)
            } else if let scrollView = controller
                .view
                .subviews
                .first as? UIScrollView
            {
                let tableView = scrollView as? UITableView
                tableView?.beginUpdates()
                scrollView.setContentOffset(.init(x: 0, y: -topBarHeight - 50), animated: true)
                tableView?.endUpdates()
            }
        }
    }

    func shineTabButton(from: UIView) {
        HapticGenerator.make(.light)
        if from is UIImageView {
            from.shineAnimation()
        } else {
            for view in from.subviews {
                shineTabButton(from: view)
            }
        }
    }

    private static func createTabPage(
        withImage icon: UIImage,
        withController controller: UIViewController,
    ) -> UIViewController {
        let navigator = NoTitleNavController()
        navigator.platformSetup()
        navigator.viewControllers = [controller]
        navigator.navigationBar.prefersLargeTitles = false
        navigator.tabBarItem = .init(
            title: "", // title,
            image: icon,
            tag: (controller.title ?? UUID().uuidString).hashValue,
        )
        return navigator
    }
}

private final class ClosedDuoRail: UIView {
    static let notificationIndex = 3

    private let capsule = UIView()
    private let compose = PostButton()
    private let badge = UILabel()
    private var buttons: [UIButton] = []
    private let railWidth: CGFloat = 58
    private let railPadding: CGFloat = 6
    private let rowHeight: CGFloat = 44
    private let composeGap: CGFloat = 12
    private let composeSize: CGFloat = 48
    private let edgePadding: CGFloat = 8
    var onSelect: ((Int, UIButton) -> Void)?

    init(items: [UITabBarItem?]) {
        super.init(frame: .zero)
        let labels = [
            NSLocalizedString("Timeline", comment: "Navigation title for the Timeline screen"),
            NSLocalizedString("Discover", comment: "Navigation title for the Discover screen"),
            String(localized: "Profile"),
            NSLocalizedString("Notifications", comment: "Navigation title for the Notifications screen"),
            NSLocalizedString("Settings", comment: "Navigation title for the Settings screen"),
        ]

        addSubview(capsule)
        capsule.backgroundColor = .secondarySystemBackground
        capsule.dropShadow(radius: 8, offset: .init(width: 0, height: 2))
        for (index, item) in items.enumerated() {
            let button = UIButton(type: .custom)
            button.tag = index
            button.setImage(item?.image?.withRenderingMode(.alwaysTemplate), for: .normal)
            button.accessibilityLabel = labels[safe: index]
            button.addTarget(self, action: #selector(selectDestination(_:)), for: .primaryActionTriggered)
            capsule.addSubview(button)
            buttons.append(button)
        }

        badge.backgroundColor = .systemPink
        badge.textColor = .white
        badge.textAlignment = .center
        badge.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        badge.layer.cornerRadius = 8
        badge.clipsToBounds = true
        badge.isAccessibilityElement = false
        badge.isUserInteractionEnabled = false
        buttons[safe: Self.notificationIndex]?.addSubview(badge)

        addSubview(compose)
        compose.dropShadow(ofColor: .black, radius: 4, offset: .zero, opacity: 0.1)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func placement(in safeFrame: CGRect, avoiding occlusions: [CGRect]) -> CGRect {
        let available = safeFrame.insetBy(dx: edgePadding, dy: edgePadding)
        guard !available.isEmpty, available.width >= railWidth, !buttons.isEmpty else { return .zero }
        let wantedHeight = railPadding * 2 + CGFloat(buttons.count) * rowHeight + composeGap + composeSize
        let right = available.maxX - railWidth - 11
        // Prefer the outside column. If a reserved region blocks it, try just
        // inside the obstruction before making the tab rows shorter.
        let columns = [right] + occlusions.map { $0.minX - railWidth }.filter {
            $0 < right && $0 >= available.minX
        }.sorted(by: >)
        var best = CGRect.zero
        for x in columns {
            var column = CGRect(x: x, y: available.minY, width: railWidth, height: available.height)
            // A camera in the corner may leave enough room above or below it.
            var gap = CGRect.zero
            for region in occlusions.sorted(by: { $0.minY < $1.minY }) where region.intersects(column) {
                let above = max(0, region.minY - column.minY)
                if above > gap.height {
                    gap = CGRect(x: x, y: column.minY, width: railWidth, height: above)
                }
                let bottom = min(region.maxY, column.maxY)
                column = CGRect(x: x, y: bottom, width: railWidth, height: column.maxY - bottom)
            }
            if column.height > gap.height { gap = column }
            if gap.height >= wantedHeight {
                best = gap
                break
            }
            if gap.height > best.height { best = gap }
        }
        let height = min(best.height, wantedHeight)
        guard height >= wantedHeight else { return .zero }
        // Always reserve the Compose slot so changing destinations doesn't move the capsule.
        return CGRect(x: best.minX, y: best.maxY - height, width: railWidth, height: height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let capsuleHeight = bounds.height - composeSize - composeGap
        guard !buttons.isEmpty, capsuleHeight > 2 * railPadding else { return }
        capsule.frame = CGRect(x: 0, y: 0, width: bounds.width, height: capsuleHeight)
        capsule.layer.cornerRadius = bounds.width / 2
        let height = (capsuleHeight - 2 * railPadding) / CGFloat(buttons.count)
        for (index, button) in buttons.enumerated() {
            button.frame = CGRect(x: railPadding, y: railPadding + CGFloat(index) * height,
                                  width: bounds.width - 2 * railPadding, height: height)
            button.layer.cornerRadius = min(button.bounds.width, height) / 2
        }
        badge.frame = CGRect(x: 23, y: 1, width: max(16, badge.intrinsicContentSize.width + 6), height: 16)
        compose.frame = CGRect(x: (bounds.width - composeSize) / 2, y: capsuleHeight + composeGap,
                               width: composeSize, height: composeSize)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self || hit === capsule ? nil : hit
    }

    func updateSelection(_ selectedIndex: Int, showsCompose: Bool) {
        for (index, button) in buttons.enumerated() {
            let selected = index == selectedIndex
            button.isSelected = selected
            button.tintColor = selected ? .accent : .secondaryLabel
            button.backgroundColor = selected ? UIColor.accent.withAlphaComponent(0.12) : .clear
            button.accessibilityTraits = selected ? [.button, .selected] : .button
        }
        compose.isHidden = !showsCompose
    }

    func setUnreadCount(_ count: Int) {
        badge.isHidden = count <= 0
        badge.text = count > 99 ? "99+" : count.formatted()
        let unreadValue: String? = count > 0 ? String.localizedStringWithFormat(NSLocalizedString("%lld notifications", comment: "Pluralized footer count of notifications"), Int64(count)) : nil
        buttons[safe: Self.notificationIndex]?.accessibilityValue = unreadValue
        setNeedsLayout()
    }

    @objc private func selectDestination(_ button: UIButton) {
        onSelect?(button.tag, button)
    }
}

private class NoTitleNavController: UINavigationController, UINavigationControllerDelegate {
    override func viewDidLoad() {
        super.viewDidLoad()
        delegate = self
        setNavigationBarHidden(topViewController is SmallTimelineController, animated: false)
    }

    func navigationController(_: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        setNavigationBarHidden(viewController is SmallTimelineController, animated: animated)
    }

    func navigationController(_: UINavigationController, didShow _: UIViewController, animated _: Bool) {
        guard let tabs = tabBarController as? TabBarController, tabs.isUsingClosedDuoRail else { return }
        tabs.view.setNeedsLayout()
    }

    override var title: String? {
        set {}
        get { nil }
    }
}
