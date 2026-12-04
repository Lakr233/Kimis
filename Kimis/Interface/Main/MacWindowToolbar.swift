//
//  MacWindowToolbar.swift
//  Kimis
//

import UIKit

#if targetEnvironment(macCatalyst)
    /// A scene owns one toolbar. Navigation replaces only the items that depend on the active page.
    final class MacWindowToolbar: NSObject, NSToolbarDelegate {
        private static let backID = NSToolbarItem.Identifier("back")
        private static let backSpaceID = NSToolbarItem.Identifier("back-space")
        private static let progressID = NSToolbarItem.Identifier("progress")
        private static let composeID = NSToolbarItem.Identifier("compose")
        private static let defaultItems: [NSToolbarItem.Identifier] = [backSpaceID, .flexibleSpace, composeID]

        private enum PageAction: String, CaseIterable {
            case markRead, search, refresh

            var id: NSToolbarItem.Identifier { NSToolbarItem.Identifier(rawValue) }

            var label: String {
                switch self {
                case .markRead: LargeNotificationController.markAllReadTitle
                case .search: NSLocalizedString("Search", comment: "Navigation title for the Search screen")
                case .refresh: NSLocalizedString("Refresh", comment: "Reload action label")
                }
            }

            var symbol: String {
                switch self {
                case .markRead: "checkmark"
                case .search: "magnifyingglass"
                case .refresh: "arrow.clockwise"
                }
            }
        }

        private weak var scene: UIWindowScene?
        private weak var root: RootController?
        private weak var toolbar: NSToolbar?
        private weak var backItem: CommandItem?
        private weak var contextItem: CommandItem?
        private weak var composeItem: CommandItem?
        private var contextPageID: ObjectIdentifier?

        init(scene: UIWindowScene, root: RootController) {
            self.scene = scene
            self.root = root
            super.init()

            // NSToolbar propagates item insertions and removals to other instances with the same identifier.
            let toolbar = NSToolbar(identifier: NSToolbar.Identifier("kimis.window-toolbar.\(scene.session.persistentIdentifier)"))
            self.toolbar = toolbar
            toolbar.delegate = self
            toolbar.displayMode = .iconOnly
            toolbar.allowsUserCustomization = false
            toolbar.autosavesConfiguration = false
            scene.titlebar?.titleVisibility = .visible
            scene.titlebar?.toolbarStyle = .unified
            scene.titlebar?.autoHidesToolbarInFullScreen = false
            scene.titlebar?.toolbar = toolbar
            refresh()
        }

        private var navigation: LLNavController? { (root?.controller as? SideBarController)?.activeNavigation }
        private var page: UIViewController? { navigation?.macCommittedPage }

        // A sheet or popover must never cause a navigation action on the stack behind it.
        var canUsePageActions: Bool {
            guard let page, let root, let navigation, !navigation.macNavigationTransitionInProgress else { return false }
            return navigation.associatedNavigationController.topViewController === page
                && root.topMostController === page
                && page.presentedViewController == nil
                && root.presentedViewController == nil
        }

        private var hasBackDestination: Bool { (navigation?.viewControllers.count ?? 0) > 1 }
        var canGoBack: Bool { canUsePageActions && hasBackDestination }

        func goBack() {
            guard canGoBack else { return }
            navigation?.popCurrent()
        }

        func compose() {
            guard canUsePageActions, let root else { return }
            ControllerRouting.pushing(tag: .post, referencer: root)
        }

        @objc private func backPressed(_: NSToolbarItem) { goBack() }
        @objc private func composePressed(_: NSToolbarItem) { compose() }

        func refresh() {
            let page = page
            let title = windowTitle(for: page)
            if scene?.title != title { scene?.title = title }
            updateBackItem()
            updateContextItems(for: page)
            refreshAvailability()
        }

        func refreshAvailability() {
            backItem?.validate()
            contextItem?.validate()
            composeItem?.validate()
        }

        /// On dismissal UIKit may clear `presentedViewController` after the appearance callback.
        func refreshAvailabilityAfterAppearance() {
            DispatchQueue.main.async { [weak self] in self?.refreshAvailability() }
        }

        private func windowTitle(for page: UIViewController?) -> String {
            switch page {
            case is LargeTimelineController:
                return NSLocalizedString("Home", comment: "Navigation title for the main timeline on Mac")
            case is CurrentUserViewController:
                return Self.profileTitle
            case let profile as UserViewController:
                if let name = profile.userProfile?.name {
                    let nickname = TextParser().trimToPlainText(from: name).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !nickname.isEmpty { return nickname }
                }
                return Self.profileTitle
            case is NoteViewController:
                return NSLocalizedString("Note", comment: "Navigation title for a note detail on Mac")
            default:
                return page?.title ?? "Kimis"
            }
        }

        private static var profileTitle: String {
            NSLocalizedString("Profile", comment: "Navigation title for a profile on Mac")
        }

        func toolbarDefaultItemIdentifiers(_: NSToolbar) -> [NSToolbarItem.Identifier] { Self.defaultItems }

        func toolbarAllowedItemIdentifiers(_: NSToolbar) -> [NSToolbarItem.Identifier] {
            Self.defaultItems + [Self.backID, Self.progressID, .space] + PageAction.allCases.map(\.id)
        }

        func toolbar(_: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar willInsert: Bool) -> NSToolbarItem? {
            switch identifier {
            case Self.backID:
                let item = makeButton(identifier, label: NSLocalizedString("Go Back", comment: "Accessibility label for navigating back"), symbol: "chevron.backward", action: #selector(backPressed(_:)))
                item.isNavigational = true
                item.visibilityPriority = .high
                item.canPerform = { [weak self] in self?.canGoBack == true }
                item.validate()
                if willInsert { backItem = item }
                return item
            case Self.backSpaceID:
                // Reserve the native Back footprint without creating a control or drawing glass.
                let space = PassiveView(width: 44)
                space.accessibilityElementsHidden = true
                let item = NSUIViewToolbarItem(itemIdentifier: identifier, uiView: space)
                item.isNavigational = true
                item.isBordered = false
                item.visibilityPriority = .high
                return item
            case Self.progressID:
                guard let (view, width) = progress(for: page) else { return nil }
                let host = PassiveView(width: width)
                if willInsert {
                    host.addSubview(view)
                    view.snp.remakeConstraints { make in
                        make.centerY.trailing.equalToSuperview()
                        make.width.equalTo(width)
                        make.height.equalToSuperview()
                    }
                }
                let item = NSUIViewToolbarItem(itemIdentifier: identifier, uiView: host)
                item.isBordered = false
                item.visibilityPriority = .low
                return item
            case Self.composeID:
                let item = makeButton(identifier, label: NSLocalizedString("New Note", comment: "Compose button accessibility label"), symbol: "square.and.pencil", action: #selector(composePressed(_:)))
                item.visibilityPriority = .high
                item.canPerform = { [weak self] in self?.canUsePageActions == true }
                item.validate()
                if willInsert { composeItem = item }
                return item
            default:
                guard let action = PageAction(rawValue: identifier.rawValue) else { return nil }
                let item = makeButton(identifier, label: action.label, symbol: action.symbol, action: #selector(contextPressed(_:)))
                item.visibilityPriority = .low
                item.canPerform = { [weak self] in self?.canPerform(action) == true }
                item.validate()
                if willInsert { contextItem = item }
                return item
            }
        }

        private func makeButton(_ identifier: NSToolbarItem.Identifier, label: String, symbol: String, action: Selector) -> CommandItem {
            let item = CommandItem(itemIdentifier: identifier)
            item.label = label
            item.paletteLabel = label
            item.toolTip = label
            item.image = UIImage(systemName: symbol)
            item.target = self
            item.action = action
            item.isBordered = true
            return item
        }

        private func updateBackItem() {
            guard let toolbar, let leading = toolbar.items.first else { return }
            let desired = hasBackDestination ? Self.backID : Self.backSpaceID
            guard leading.itemIdentifier != desired else { return }
            toolbar.removeItem(at: 0)
            toolbar.insertItem(withItemIdentifier: desired, at: 0)
        }

        private func updateContextItems(for page: UIViewController?) {
            let pageID = page.map(ObjectIdentifier.init)
            guard let toolbar, contextPageID != pageID else { return }
            contextPageID = pageID
            contextItem = nil
            // Keep Compose anchored at the trailing edge, even when the page has no actions.
            let contextIndex = 2
            while toolbar.items.count > Self.defaultItems.count {
                toolbar.removeItem(at: contextIndex)
            }
            var insertionIndex = contextIndex
            if progress(for: page) != nil {
                toolbar.insertItem(withItemIdentifier: Self.progressID, at: insertionIndex)
                insertionIndex += 1
            }
            if let action = pageAction(for: page) {
                toolbar.insertItem(withItemIdentifier: action.id, at: insertionIndex)
                toolbar.insertItem(withItemIdentifier: .space, at: insertionIndex + 1)
            }
        }

        private func pageAction(for page: UIViewController?) -> PageAction? {
            switch page {
            case is LargeNotificationController: .markRead
            case is HashtagTrendController: .search
            case is LargeUsersListController: .refresh
            default: nil
            }
        }

        private func progress(for page: UIViewController?) -> (view: UIView, width: CGFloat)? {
            switch page {
            case let notifications as LargeNotificationController: (notifications.indicator, 20)
            case let users as LargeUsersListController: (users.refreshIndicator, 20)
            case is HashtagTrendController: nil
            default: (page as? ViewController)?.macSupplementaryView
            }
        }

        private func canPerform(_ action: PageAction) -> Bool {
            canUsePageActions && pageAction(for: page) == action && (page as? LargeUsersListController)?.isLoading != true
        }

        @objc private func contextPressed(_ item: NSToolbarItem) {
            guard let action = PageAction(rawValue: item.itemIdentifier.rawValue), canPerform(action) else { return }
            switch action {
            case .markRead: (page as? LargeNotificationController)?.markNewestAsRead()
            case .search: (page as? HashtagTrendController)?.openSearch()
            case .refresh: (page as? LargeUsersListController)?.refreshItems()
            }
        }
    }

    // Automatic AppKit validation also covers transient UIKit overlays that do not send
    // appearance callbacks to the scene root (e.g. alerts and popovers).
    private final class CommandItem: NSToolbarItem {
        var canPerform: (() -> Bool)?

        override func validate() {
            let enabled = canPerform?() == true
            if isEnabled != enabled { isEnabled = enabled }
        }
    }

    /// Noninteractive toolbar content; AppKit supplies no glass for unbordered items.
    private final class PassiveView: UIView {
        private let slotSize: CGSize
        override var intrinsicContentSize: CGSize { slotSize }

        init(width: CGFloat) {
            slotSize = CGSize(width: width, height: 32)
            super.init(frame: CGRect(origin: .zero, size: slotSize))
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }
    }

    /// Settings and compose are form sheets: their presenter may not get appearance callbacks.
    class WindowModalNavigationController: UINavigationController {
        private weak var macToolbar: MacWindowToolbar?

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            updateToolbar()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            updateToolbar()
        }

        private func updateToolbar() {
            let window = viewIfLoaded?.window ?? presentingViewController?.viewIfLoaded?.window
            if let root = window?.rootViewController as? RootController { macToolbar = root.macToolbar }
            macToolbar?.refreshAvailabilityAfterAppearance()
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            macToolbar?.refreshAvailabilityAfterAppearance()
        }
    }
#else
    typealias WindowModalNavigationController = UINavigationController
#endif
