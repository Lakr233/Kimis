//
//  SideBarController.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/5/8.
//

import Combine
import UIKit

class SideBarController: ViewController, UINavigationControllerDelegate {
    private let controlPanel: SideBarControlPanelView
    private var _contentController: UIViewController
    var contentController: UIViewController {
        set {
            _contentController.removeViewAndControllerFromParentViewController()
            _contentController = newValue
            addChildViewController(newValue, toContainerView: view)
            newValue.view.snp.remakeConstraints { make in
                make.top.right.bottom.equalToSuperview()
                make.left.equalTo(controlPanel.snp.right)
            }
            // Sidebar tabs reuse their controllers, so refresh the profile title before the next frame.
            if let split = newValue as? LLSplitController,
               let nav = split.leftController as? LLNavController
            {
                nav.syncProfileTitleVisibilityOnEntry()
            }
            #if targetEnvironment(macCatalyst)
                UIMenuSystem.main.setNeedsRevalidate()
            #endif
        }
        get { _contentController }
    }

    var activeSearch: SearchController? {
        activeTopViewController as? SearchController
    }

    var activeNavigationController: UINavigationController? {
        if let split = contentController as? LLSplitController,
           let nav = split.leftController as? LLNavController
        {
            return nav.associatedNavigationController
        }
        if let nav = contentController as? LLNavController {
            return nav.associatedNavigationController
        }
        return contentController as? UINavigationController
    }

    var activeTopViewController: UIViewController? {
        activeNavigationController?.topViewController
    }

    var activeTimeline: TimelineController? {
        activeTopViewController as? TimelineController
    }

    var canStepTimeline: Bool {
        activeTimeline?.canStepEndpoint == true
    }

    func selectTab(at index: Int) {
        loadViewIfNeeded()
        controlPanel.activateItem(at: index)
    }

    func focusSearch() {
        loadViewIfNeeded()
        let index = SideBarControlPanelView.searchIndex
        guard let split = controlPanel.controlList[safe: index]?.controller as? LLSplitController,
              let nav = split.leftController as? LLNavController,
              let search = nav.viewControllers.first as? SearchController
        else { return }
        if contentController !== split {
            UIView.performWithoutAnimation {
                contentController = split
                view.layoutIfNeeded()
            }
            controlPanel.highLightIndex = index
        }
        if nav.associatedNavigationController.viewControllers.count > 1 {
            nav.associatedNavigationController.popToRootViewController(animated: false)
        }
        search.focusSearchField()
    }

    func stepTimeline(delta: Int) {
        activeTimeline?.selectRelativeEndpoint(delta: delta)
    }

    func refreshCurrentDestination() {
        guard let top = activeTopViewController else { return }
        if let timeline = top as? TimelineController {
            timeline.refreshSelectedFeed()
        } else if let search = top as? SearchController {
            search.refreshContent()
        } else if let notifications = top as? NotificationController {
            notifications.source?.notifications.fetchNotification(direction: .new)
        } else if let favorites = top as? BookmarkController {
            favorites.source?.bookmark.reloadBookmark()
        } else if let profile = top as? UserViewController {
            profile.performReload()
        } else if let note = top as? NoteViewController {
            note.updateDataSource(canFetch: true)
        } else if let hashtag = top as? HashtagNoteController {
            hashtag.hashtagTableView?.updateFetchRequest.send(true)
        } else if let users = top as? UsersListController {
            users.refreshItems()
        }
    }

    func restoreSearch(_ snapshot: SearchController.Snapshot) {
        loadViewIfNeeded()
        let index = SideBarControlPanelView.searchIndex
        guard let split = controlPanel.controlList[safe: index]?.controller as? LLSplitController,
              let nav = split.leftController as? LLNavController,
              let search = nav.viewControllers.first as? SearchController
        else { return }
        search.restore(snapshot)
        nav.associatedNavigationController.popToRootViewController(animated: false)
        contentController = split
        controlPanel.highLightIndex = index
    }

    init() {
        controlPanel = .init()
        let controller: UIViewController
        if let first = controlPanel.controlList.first?.controller {
            controller = first
        } else {
            assertionFailure()
            controller = .init()
        }
        _contentController = controller
        super.init(nibName: nil, bundle: nil)
        // do the setup
        contentController = controller
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        #if DEBUG
            print("\(#file) \(#function)")
        #endif
        controlPanel.parent = nil
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        platformSetup()

        view.addSubview(controlPanel)
        addChildViewController(contentController, toContainerView: view)

        controlPanel.parent = self
        controlPanel.snp.makeConstraints { make in
            make.left.equalToSuperview()
            #if targetEnvironment(macCatalyst)
                make.width.equalTo(88)
            #else
                make.width.equalTo(78)
            #endif
            make.top.equalToSuperview()
            make.bottom.equalToSuperview()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        view.setNeedsLayout()
    }
}

private class SideBarControlPanelView: UIView {
    static let searchIndex = 1

    let controlList: [SideBarControlPanelView.PanelButton]

    var highLightIndex: Int = -1 {
        didSet {
            controlList.forEach { $0.displaying.tintColor = .systemBlackAndWhite.withAlphaComponent(0.5) }
            guard let item = controlList[safe: highLightIndex] else {
                return
            }
            item.displaying.tintColor = .accent
        }
    }

    weak var parent: SideBarController?

    let stackView: UIStackView = {
        let view = UIStackView()
        view.axis = .vertical
        view.spacing = 6
        return view
    }()

    #if targetEnvironment(macCatalyst)
        let container: UIScrollView = {
            let view = SideBarRailScrollView()
            view.showsVerticalScrollIndicator = false
            view.showsHorizontalScrollIndicator = false
            return view
        }()
    #else
        let container: UIScrollView = {
            let view = UIScrollView()
            view.showsVerticalScrollIndicator = false
            view.showsHorizontalScrollIndicator = false
            return view
        }()
    #endif

    let postButton = PostButton()

    init() {
        let timeline = PanelButton(
            target: { SideBarControlPanelView.makeMainScene(LargeTimelineController()) },
            image: .fluent(.home_filled),
            accessibilityLabel: NSLocalizedString("Timeline", comment: "Navigation title for the Timeline screen"),
            accessibilityIdentifier: "navigation.timeline",
            shortcutHint: "⌘1",
        )
        let search = PanelButton(
            target: { SideBarControlPanelView.makeMainScene(SearchController(showsBookmarks: false)) },
            image: .fluent(.search_filled),
            accessibilityLabel: NSLocalizedString("Search", comment: "Navigation title for the Search screen"),
            accessibilityIdentifier: "navigation.search",
            shortcutHint: "⌘2",
        )
        let notifications = PanelButton(
            target: { SideBarControlPanelView.makeMainScene(LargeNotificationController()) },
            image: .fluent(.alert_filled),
            badgeCountPublisher: Account.shared.source?.notifications.$badgeCount,
            accessibilityLabel: NSLocalizedString("Notifications", comment: "Navigation title for the Notifications screen"),
            accessibilityIdentifier: "navigation.notifications",
            shortcutHint: "⌘3",
        )
        let favorites = PanelButton(
            target: { SideBarControlPanelView.makeMainScene(BookmarkController()) },
            image: .fluent(.bookmark_filled),
            accessibilityLabel: String(localized: "Favorites"),
            accessibilityIdentifier: "navigation.favorites",
            shortcutHint: "⌘4",
        )
        let profile = PanelButton(
            target: { SideBarControlPanelView.makeMainScene(CurrentUserViewController()) },
            displayingView: AccountAvatarView(),
            accessibilityLabel: String(localized: "Profile"),
            accessibilityIdentifier: "navigation.profile",
            shortcutHint: "⌘5",
        )
        let settings = PanelButton(
            image: .fluent(.settings_filled),
            action: SettingController.show(from:),
            shortcutHint: "⌘,",
        )

        controlList = [
            timeline,
            search,
            notifications,
            favorites,
            profile,
            settings,
        ]

        super.init(frame: .zero)

        backgroundColor = .accent.withAlphaComponent(0.05)
        addSubview(container)
        container.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
        container.addSubview(stackView)
        #if targetEnvironment(macCatalyst)
            stackView.alignment = .center
            let topSpacer = MacWindowDragView(frame: .zero)
            stackView.addArrangedSubview(topSpacer)
            topSpacer.snp.makeConstraints { make in
                make.height.equalTo(40)
                make.width.equalTo(88)
            }
            stackView.snp.makeConstraints { make in
                make.top.equalToSuperview()
                make.centerX.equalToSuperview()
            }
        #else
            stackView.snp.makeConstraints { make in
                make.center.equalToSuperview()
            }
        #endif
        addSubview(postButton)
        postButton.snp.makeConstraints { make in
            make.centerX.equalTo(self)
            make.height.equalTo(postButton.snp.width)
            #if targetEnvironment(macCatalyst)
                make.width.equalTo(self).inset(20)
                make.bottom.equalTo(self).inset(20)
            #else
                make.width.equalTo(self).inset(16)
                make.bottom.equalTo(self).inset(16)
            #endif
        }
        for button in controlList {
            button.button.addTarget(self, action: #selector(buttonTouched(_:)), for: .touchUpInside)
            stackView.addArrangedSubview(button)
        }
        // didSet will not work inside init
        withMainActor { self.highLightIndex = 0 }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError()
    }

    private static func makeMainScene(_ root: ViewController) -> LLSplitController {
        LLSplitController(
            left: LLNavController(rootViewController: root),
            right: LLNavController(rootViewController: HashtagTrendController()),
            // Keep the inspector factory for reuse without loading it in the live layout.
            showsRightPanel: false,
        )
    }

    #if DEBUG
        var flexCount = 0
    #endif

    func activateItem(at index: Int) {
        guard let button = controlList[safe: index] else { return }
        activate(button: button)
    }

    @objc func buttonTouched(_ sender: Any) {
        guard let sender = sender as? UIView,
              let button = sender.superview as? PanelButton
        else {
            assertionFailure()
            return
        }
        activate(button: button)
    }

    private func activate(button: PanelButton) {
        guard let parent else {
            assertionFailure()
            return
        }
        if let action = button.action {
            button.displaying.shineAnimation()
            action(parent)
            return
        }
        guard let controller = button.controller else { return }
        button.displaying.shineAnimation()
        if parent.contentController === controller {
            handleReselect(on: parent)
        } else {
            UIView.performWithoutAnimation {
                parent.contentController = controller
                parent.view.layoutIfNeeded()
            }
        }
        highLightIndex = controlList.firstIndex(of: button) ?? -1
    }

    private func handleReselect(on parent: SideBarController) {
        guard let nav = parent.activeNavigationController else { return }
        if nav.viewControllers.count > 1 {
            nav.popToRootViewController(animated: true)
            return
        }
        guard let root = nav.topViewController else { return }
        if let timeline = root as? TimelineController {
            timeline.scrollSelectedFeedToTop()
        } else if let search = root as? SearchController {
            search.scrollToTop()
        } else if let favorites = root as? BookmarkController {
            let table = favorites.tableView
            table.setContentOffset(.init(x: 0, y: -table.adjustedContentInset.top), animated: true)
        } else if let notifications = root as? NotificationController {
            let table = notifications.tableView
            table.setContentOffset(.init(x: 0, y: -table.adjustedContentInset.top), animated: true)
        } else if let profile = root as? UserViewController {
            let table = profile.tableView
            table.setContentOffset(.init(x: 0, y: -table.adjustedContentInset.top), animated: true)
        }
    }
}

private extension SideBarControlPanelView {
    class PanelButton: UIView {
        private var controllerCache: UIViewController?
        var controller: UIViewController? {
            assert(Thread.isMainThread)
            guard let target else { return nil }
            if let cache = controllerCache {
                return cache
            } else {
                let cache = target()
                controllerCache = cache
                return cache
            }
        }

        let target: (() -> UIViewController)?
        let action: ((UIViewController) -> Void)?
        @DefaultButton
        var button: UIButton
        let displaying: UIView

        let badgeView: UIView = .init()
        let badgeLabel: UILabel = {
            let label = UILabel()
            label.font = .monospacedDigitSystemFont(ofSize: 10, weight: .bold)
            label.textColor = .white
            label.textAlignment = .center
            return label
        }()
        var cancellable: Set<AnyCancellable> = .init()

        convenience init(
            target: @escaping () -> (UIViewController),
            image: UIImage,
            badgeCountPublisher: Published<Int>.Publisher? = nil,
            accessibilityLabel: String? = nil,
            accessibilityIdentifier: String? = nil,
            shortcutHint: String? = nil,
        ) {
            let imageView = UIImageView()
            imageView.image = image
            imageView.contentMode = .scaleAspectFit
            self.init(
                target: target,
                displayingView: imageView,
                badgeCountPublisher: badgeCountPublisher,
                accessibilityLabel: accessibilityLabel,
                accessibilityIdentifier: accessibilityIdentifier,
                shortcutHint: shortcutHint,
            )
        }

        convenience init(
            image: UIImage,
            action: @escaping (UIViewController) -> Void,
            shortcutHint: String? = nil,
        ) {
            let imageView = UIImageView(image: image)
            imageView.contentMode = .scaleAspectFit
            let label = NSLocalizedString("Settings", comment: "Navigation title for the Settings screen")
            self.init(
                target: nil,
                displayingView: imageView,
                action: action,
                accessibilityLabel: label,
                accessibilityIdentifier: "navigation.settings",
                shortcutHint: shortcutHint,
            )
        }

        init(
            target: (() -> UIViewController)?,
            displayingView: UIView,
            badgeCountPublisher: Published<Int>.Publisher? = nil,
            action: ((UIViewController) -> Void)? = nil,
            accessibilityLabel: String? = nil,
            accessibilityIdentifier: String? = nil,
            shortcutHint: String? = nil,
        ) {
            self.target = target
            self.action = action
            displaying = displayingView
            super.init(frame: .zero)
            addSubview(displaying)
            addSubview(button)
            displaying.snp.makeConstraints { make in
                make.center.equalToSuperview()
                make.width.equalTo(24)
                make.height.equalTo(24)
            }
            displaying.tintColor = .gray
            button.snp.makeConstraints { make in
                make.edges.equalToSuperview()
            }
            if let accessibilityLabel {
                button.accessibilityLabel = accessibilityLabel
                #if targetEnvironment(macCatalyst)
                    let tip = shortcutHint.map { "\(accessibilityLabel) (\($0))" } ?? accessibilityLabel
                    button.addInteraction(UIToolTipInteraction(defaultToolTip: tip))
                #endif
            }
            if let accessibilityIdentifier {
                button.accessibilityIdentifier = accessibilityIdentifier
            }
            snp.makeConstraints { make in
                make.width.equalTo(50)
                make.height.equalTo(50)
            }

            let badgeHeight: CGFloat = 16
            addSubview(badgeView)
            badgeView.backgroundColor = .systemPink
            badgeView.isUserInteractionEnabled = false
            badgeView.layer.cornerRadius = badgeHeight / 2
            badgeView.clipsToBounds = true
            badgeView.addSubview(badgeLabel)
            badgeLabel.snp.makeConstraints { make in
                make.top.bottom.equalToSuperview()
                make.leading.trailing.equalToSuperview().inset(4)
            }
            badgeView.snp.makeConstraints { make in
                make.centerX.equalTo(displayingView.snp.right).offset(1)
                make.centerY.equalTo(displayingView.snp.top).offset(-1)
                make.height.equalTo(badgeHeight)
                make.width.greaterThanOrEqualTo(badgeHeight)
            }

            badgeView.isHidden = true

            if let badgeCountPublisher {
                badgeCountPublisher
                    .removeDuplicates()
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] count in
                        guard let self else { return }
                        if count > 0 {
                            badgeLabel.text = count > 99 ? "99+" : String(count)
                            badgeView.isHidden = false
                            button.accessibilityValue = String(count)
                        } else {
                            badgeLabel.text = nil
                            badgeView.isHidden = true
                            button.accessibilityValue = nil
                        }
                    }
                    .store(in: &cancellable)
            }
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError()
        }
    }
}

#if targetEnvironment(macCatalyst)
    private final class SideBarRailScrollView: UIScrollView {
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            performMacCatalystWindowDrag()
            super.touchesBegan(touches, with: event)
        }
    }
#endif
