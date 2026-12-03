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
            #if targetEnvironment(macCatalyst)
                macToolbar?.refresh()
            #else
                // Sidebar tabs reuse their controllers, so refresh the profile title before the next frame.
                if let split = newValue as? LLSplitController,
                   let nav = split.leftController as? LLNavController
                {
                    nav.syncProfileTitleVisibilityOnEntry()
                }
            #endif
        }
        get { _contentController }
    }

    #if targetEnvironment(macCatalyst)
        var macToolbar: MacWindowToolbar? { (parent as? RootController)?.macToolbar }

        var activeNavigation: LLNavController? {
            (contentController as? LLSplitController)?.leftController as? LLNavController
        }
    #endif

    var activeSearch: SearchController? {
        let nav = (contentController as? LLSplitController)?.leftController as? LLNavController
        return nav?.associatedNavigationController.topViewController as? SearchController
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

    let container: UIScrollView = {
        let view = UIScrollView()
        view.showsVerticalScrollIndicator = false
        view.showsHorizontalScrollIndicator = false
        return view
    }()

    #if !targetEnvironment(macCatalyst)
        let postButton = PostButton()
    #endif

    init() {
        let favorites = PanelButton(
            target: { SideBarControlPanelView.makeMainScene(BookmarkController()) },
            image: .fluent(.bookmark_filled),
        )
        favorites.button.accessibilityLabel = String(localized: "Favorites")
        favorites.button.accessibilityIdentifier = "navigation.favorites"

        controlList = [
            .init(
                target: { SideBarControlPanelView.makeMainScene(LargeTimelineController()) },
                image: .fluent(.home_filled),
            ),
            .init(
                target: { SideBarControlPanelView.makeMainScene(SearchController(showsBookmarks: false)) },
                image: .fluent(.search_filled),
            ),
            .init(
                target: { SideBarControlPanelView.makeMainScene(LargeNotificationController()) },
                image: .fluent(.alert_filled),
                badgePublisher: Account.shared.source?.notifications.$badge,
            ),
            favorites,
            .init(
                target: { SideBarControlPanelView.makeMainScene(CurrentUserViewController()) },
                displayingView: AccountAvatarView(),
            ),
            .init(
                image: .fluent(.settings_filled),
                action: SettingController.show(from:),
            ),
        ]

        super.init(frame: .zero)

        backgroundColor = .accent.withAlphaComponent(0.05)
        addSubview(container)
        container.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
        container.addSubview(stackView)
        #if targetEnvironment(macCatalyst)
            stackView.snp.makeConstraints { make in
                make.top.equalTo(container.contentLayoutGuide).offset(8)
                make.bottom.equalTo(container.contentLayoutGuide).inset(8)
                make.centerX.equalTo(container.frameLayoutGuide)
                make.width.equalTo(container.frameLayoutGuide)
            }
            stackView.alignment = .center
        #else
            stackView.snp.makeConstraints { make in
                make.center.equalToSuperview()
            }
        #endif
        #if !targetEnvironment(macCatalyst)
            addSubview(postButton)
            postButton.snp.makeConstraints { make in
                make.centerX.equalTo(self)
                make.height.equalTo(postButton.snp.width)
                make.width.equalTo(self).inset(16)
                make.bottom.equalTo(self).inset(16)
            }
        #endif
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

    @objc func buttonTouched(_ sender: Any) {
        guard let sender = sender as? UIView,
              let button = sender.superview as? PanelButton,
              let parent
        else {
            assertionFailure()
            return
        }
        if let action = button.action {
            button.displaying.shineAnimation()
            action(parent)
            return
        }
        guard let controller = button.controller else { return }
        UIView.setAnimationsEnabled(false)
        defer { withMainActor(delay: 0.5) {
            // 防止 table view 因为窗口大小改变突然弄的很难看
            UIView.setAnimationsEnabled(true)
        } }
        button.displaying.shineAnimation()
        if parent.contentController === controller {
            let lookup: UIViewController = parent.contentController

            if let search = parent.activeSearch {
                search.scrollToTop()
            } else if let split = lookup as? LLSplitController,
                      let nav = split.leftController as? LLNavController
            {
                nav.associatedNavigationController.popToRootViewController(animated: true)
            } else if let nav = lookup as? LLNavController {
                nav.associatedNavigationController.popToRootViewController(animated: true)
            } else if let nav = lookup as? UINavigationController {
                nav.popToRootViewController(animated: true)
            }
        } else {
            parent.contentController = controller
        }
        highLightIndex = controlList.firstIndex(of: button) ?? -1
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
        var cancellable: Set<AnyCancellable> = .init()

        convenience init(
            target: @escaping () -> (UIViewController),
            image: UIImage,
            badgePublisher: Published<Bool>.Publisher? = nil,
        ) {
            let imageView = UIImageView()
            imageView.image = image
            imageView.contentMode = .scaleAspectFit
            self.init(target: target, displayingView: imageView, badgePublisher: badgePublisher)
        }

        convenience init(image: UIImage, action: @escaping (UIViewController) -> Void) {
            let imageView = UIImageView(image: image)
            imageView.contentMode = .scaleAspectFit
            self.init(target: nil, displayingView: imageView, action: action)
            button.accessibilityLabel = NSLocalizedString("Settings", comment: "Navigation title for the Settings screen")
        }

        init(
            target: (() -> UIViewController)?,
            displayingView: UIView,
            badgePublisher: Published<Bool>.Publisher? = nil,
            action: ((UIViewController) -> Void)? = nil,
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
            snp.makeConstraints { make in
                make.width.equalTo(50)
                make.height.equalTo(50)
            }

            let badgeSize: CGFloat = 8
            addSubview(badgeView)
            badgeView.backgroundColor = .systemPink.withAlphaComponent(0.9)
            badgeView.snp.makeConstraints { make in
                make.top.right.equalTo(displayingView)
                make.width.height.equalTo(badgeSize)
            }
            badgeView.layer.cornerRadius = badgeSize / 2

            badgeView.isHidden = true

            if let badgePublisher {
                badgePublisher
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] output in
                        self?.badgeView.isHidden = !output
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
