//
//  MacWindowToolbar.swift
//  Kimis
//

import UIKit

#if targetEnvironment(macCatalyst)
    /// A scene owns one toolbar. Switching pages updates its state, not its item layout.
    final class MacWindowToolbar: NSObject, NSToolbarDelegate {
        private static let backID = NSToolbarItem.Identifier("back")
        private static let contextID = NSToolbarItem.Identifier("context")
        private static let composeID = NSToolbarItem.Identifier("compose")
        private static let items: [NSToolbarItem.Identifier] = [backID, .flexibleSpace, contextID, composeID]

        private weak var scene: UIWindowScene?
        private weak var root: RootController?
        private weak var backItem: CommandItem?
        private weak var contextItem: ContextItem?
        private weak var composeItem: CommandItem?
        private var contextPageID: ObjectIdentifier?

        init(scene: UIWindowScene, root: RootController) {
            self.scene = scene
            self.root = root
            super.init()

            let toolbar = NSToolbar(identifier: NSToolbar.Identifier("kimis.window-toolbar"))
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

        var canGoBack: Bool { canUsePageActions && (navigation?.viewControllers.count ?? 0) > 1 }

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
            updateContextItem(for: page)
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

        func toolbarDefaultItemIdentifiers(_: NSToolbar) -> [NSToolbarItem.Identifier] { Self.items }
        func toolbarAllowedItemIdentifiers(_: NSToolbar) -> [NSToolbarItem.Identifier] { Self.items }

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
            case Self.contextID:
                let slot = ContextSlotView()
                let item = ContextItem(itemIdentifier: identifier, uiView: slot)
                item.canPerform = { [weak self] in
                    guard let self, canUsePageActions else { return false }
                    return (page as? LargeUsersListController)?.isLoading != true
                }
                item.visibilityPriority = .low
                if willInsert {
                    contextItem = item
                    contextPageID = nil
                    updateContextItem(for: page)
                }
                item.validate()
                return item
            case Self.composeID:
                let item = makeButton(identifier, label: NSLocalizedString("New Note", comment: "Compose button accessibility label"), symbol: "square.and.pencil", action: #selector(composePressed(_:)))
                item.visibilityPriority = .high
                item.canPerform = { [weak self] in self?.canUsePageActions == true }
                item.validate()
                if willInsert { composeItem = item }
                return item
            default:
                return nil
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

        private func updateContextItem(for page: UIViewController?) {
            let pageID = page.map(ObjectIdentifier.init)
            guard let item = contextItem, let slot = item.uiView as? ContextSlotView,
                  contextPageID != pageID else { return }
            contextPageID = pageID
            slot.install((page as? ViewController)?.macSupplementaryView)

            // Keep button actions available in the native overflow menu as well as in the hosted view.
            let action: UIAction?
            let button: UIButton?
            switch page {
            case let notifications as LargeNotificationController:
                button = notifications.checker
                action = UIAction(title: LargeNotificationController.markAllReadTitle) { [weak self, weak notifications] _ in
                    guard self?.canUsePageActions == true, self?.page === notifications else { return }
                    notifications?.markNewestAsRead()
                }
            case let trending as HashtagTrendController:
                button = trending.macSupplementaryView?.view as? UIButton
                action = UIAction(title: NSLocalizedString("Search", comment: "Navigation title for the Search screen")) { [weak self, weak trending] _ in
                    guard self?.canUsePageActions == true, self?.page === trending else { return }
                    trending?.openSearch()
                }
            case let users as LargeUsersListController:
                button = users.refreshButton
                action = UIAction(title: NSLocalizedString("Refresh", comment: "Reload action label")) { [weak self, weak users] _ in
                    guard self?.canUsePageActions == true, self?.page === users, users?.isLoading == false else { return }
                    users?.refreshItems()
                }
            default:
                action = nil
                button = nil
            }
            slot.actionButton = button
            item.label = action?.title ?? ""
            item.itemMenuFormRepresentation = action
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

    private final class ContextItem: NSUIViewToolbarItem {
        var canPerform: (() -> Bool)?

        override func validate() {
            let enabled = canPerform?() == true
            (uiView as? ContextSlotView)?.setActionEnabled(enabled)
            // Leave the host enabled: its progress indicators must remain available.
            if let menuAction = itemMenuFormRepresentation as? UIAction {
                let attributes: UIMenuElement.Attributes = enabled ? [] : .disabled
                if menuAction.attributes != attributes {
                    menuAction.attributes = attributes
                    itemMenuFormRepresentation = menuAction
                }
            }
        }
    }

    /// AppKit retains this fixed-size slot even when the active page has no controls.
    private final class ContextSlotView: UIView {
        weak var actionButton: UIButton?
        private var buttonWasEnabled: Bool?

        override var intrinsicContentSize: CGSize { CGSize(width: 100, height: 32) }

        init() {
            super.init(frame: CGRect(x: 0, y: 0, width: 100, height: 32))
            accessibilityElementsHidden = true
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        func setActionEnabled(_ enabled: Bool) {
            if enabled, let buttonWasEnabled {
                actionButton?.isEnabled = buttonWasEnabled
                self.buttonWasEnabled = nil
            } else if !enabled, buttonWasEnabled == nil, let actionButton {
                buttonWasEnabled = actionButton.isEnabled
                actionButton.isEnabled = false
            }
        }

        func install(_ content: (view: UIView, width: CGFloat)?) {
            setActionEnabled(true)
            actionButton = nil
            subviews.forEach { $0.removeFromSuperview() }
            accessibilityElementsHidden = content == nil
            guard let (view, width) = content else { return }
            addSubview(view)
            view.snp.remakeConstraints { make in
                make.trailing.top.bottom.equalToSuperview()
                make.width.equalTo(width)
            }
        }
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
