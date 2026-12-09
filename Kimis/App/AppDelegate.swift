//
//  AppDelegate.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/14.
//

import AVKit
import BackgroundTasks
import SPIndicator
import UIKit

class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_: UIApplication, didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        UINavigationBar.appearance().tintColor = .accent
        prepareAppTasks()
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { result, error in
            print("[*] request notification permission result \(result) \(error?.localizedDescription ?? "nil")")
        }
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options _: UIScene.ConnectionOptions) -> UISceneConfiguration {
        // Called when a new scene session is being created.
        // Use this method to select a configuration to create the new scene with.
        UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
    }

    func applicationWillTerminate(_ application: UIApplication) {
        print("[*] \(application) \(#function)")
        // clean up
        try? FileManager.default.removeItem(at: temporaryDirectory)
    }

    #if targetEnvironment(macCatalyst)
        private var activeMacRootController: RootController? {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let orderedScenes = scenes.filter { $0.activationState == .foregroundActive }
                + scenes.filter { $0.activationState != .foregroundActive }
            for scene in orderedScenes {
                if let root = scene.windows.first(where: { $0.isKeyWindow && $0.rootViewController is RootController })?.rootViewController as? RootController {
                    return root
                }
                if let root = scene.windows.compactMap({ $0.rootViewController as? RootController }).first {
                    return root
                }
            }
            return nil
        }

        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            switch action {
            case #selector(RootController.macMenuOpenSettings(_:)),
                 #selector(RootController.macMenuComposeNote(_:)),
                 #selector(RootController.macMenuSelectTimeline(_:)),
                 #selector(RootController.macMenuSelectSearch(_:)),
                 #selector(RootController.macMenuSelectNotifications(_:)),
                 #selector(RootController.macMenuSelectFavorites(_:)),
                 #selector(RootController.macMenuSelectProfile(_:)),
                 #selector(RootController.macMenuFocusSearch(_:)),
                 #selector(RootController.macMenuPreviousTimeline(_:)),
                 #selector(RootController.macMenuNextTimeline(_:)),
                 #selector(RootController.macMenuRefresh(_:)):
                return activeMacRootController?.canPerformAction(action, withSender: sender) ?? false
            default:
                return super.canPerformAction(action, withSender: sender)
            }
        }

        @objc func macMenuOpenSettings(_ sender: Any?) { activeMacRootController?.macMenuOpenSettings(sender) }
        @objc func macMenuComposeNote(_ sender: Any?) { activeMacRootController?.macMenuComposeNote(sender) }
        @objc func macMenuSelectTimeline(_ sender: Any?) { activeMacRootController?.macMenuSelectTimeline(sender) }
        @objc func macMenuSelectSearch(_ sender: Any?) { activeMacRootController?.macMenuSelectSearch(sender) }
        @objc func macMenuSelectNotifications(_ sender: Any?) { activeMacRootController?.macMenuSelectNotifications(sender) }
        @objc func macMenuSelectFavorites(_ sender: Any?) { activeMacRootController?.macMenuSelectFavorites(sender) }
        @objc func macMenuSelectProfile(_ sender: Any?) { activeMacRootController?.macMenuSelectProfile(sender) }
        @objc func macMenuFocusSearch(_ sender: Any?) { activeMacRootController?.macMenuFocusSearch(sender) }
        @objc func macMenuPreviousTimeline(_ sender: Any?) { activeMacRootController?.macMenuPreviousTimeline(sender) }
        @objc func macMenuNextTimeline(_ sender: Any?) { activeMacRootController?.macMenuNextTimeline(sender) }
        @objc func macMenuRefresh(_ sender: Any?) { activeMacRootController?.macMenuRefresh(sender) }

        override func buildMenu(with builder: UIMenuBuilder) {
            super.buildMenu(with: builder)
            guard builder.system == .main else { return }

            builder.remove(menu: .find)

            let settingsCommand = UIKeyCommand(
                title: NSLocalizedString("Settings", comment: "Navigation title for the Settings screen") + "…",
                action: #selector(RootController.macMenuOpenSettings(_:)),
                input: ",",
                modifierFlags: .command,
            )
            let preferencesMenu = UIMenu(
                title: "",
                image: nil,
                identifier: .preferences,
                options: .displayInline,
                children: [settingsCommand],
            )
            if builder.menu(for: .preferences) != nil {
                builder.replace(menu: .preferences, with: preferencesMenu)
            } else {
                builder.insertSibling(preferencesMenu, afterMenu: .about)
            }

            let composeCommand = UIKeyCommand(
                title: NSLocalizedString("New Note", comment: "Compose button accessibility label"),
                action: #selector(RootController.macMenuComposeNote(_:)),
                input: "n",
                modifierFlags: .command,
            )
            let newNoteMenu = UIMenu(
                title: "",
                image: nil,
                identifier: UIMenu.Identifier("wiki.qaq.kimis.menu.newNote"),
                options: .displayInline,
                children: [composeCommand],
            )
            builder.insertChild(newNoteMenu, atStartOfMenu: .file)

            let navigationMenu = UIMenu(
                title: "",
                image: nil,
                identifier: UIMenu.Identifier("wiki.qaq.kimis.menu.navigation"),
                options: .displayInline,
                children: [
                    UIKeyCommand(
                        title: NSLocalizedString("Timeline", comment: "Navigation title for the Timeline screen"),
                        action: #selector(RootController.macMenuSelectTimeline(_:)),
                        input: "1",
                        modifierFlags: .command,
                    ),
                    UIKeyCommand(
                        title: NSLocalizedString("Search", comment: "Navigation title for the Search screen"),
                        action: #selector(RootController.macMenuSelectSearch(_:)),
                        input: "2",
                        modifierFlags: .command,
                    ),
                    UIKeyCommand(
                        title: NSLocalizedString("Notifications", comment: "Navigation title for the Notifications screen"),
                        action: #selector(RootController.macMenuSelectNotifications(_:)),
                        input: "3",
                        modifierFlags: .command,
                    ),
                    UIKeyCommand(
                        title: NSLocalizedString("Favorites", comment: "Discover row and screen title for favorited notes"),
                        action: #selector(RootController.macMenuSelectFavorites(_:)),
                        input: "4",
                        modifierFlags: .command,
                    ),
                    UIKeyCommand(
                        title: String(localized: "Profile"),
                        action: #selector(RootController.macMenuSelectProfile(_:)),
                        input: "5",
                        modifierFlags: .command,
                    ),
                ],
            )

            let feedMenu = UIMenu(
                title: "",
                image: nil,
                identifier: UIMenu.Identifier("wiki.qaq.kimis.menu.feed"),
                options: .displayInline,
                children: [
                    UIKeyCommand(
                        title: NSLocalizedString("Search", comment: "Navigation title for the Search screen") + "…",
                        action: #selector(RootController.macMenuFocusSearch(_:)),
                        input: "f",
                        modifierFlags: .command,
                    ),
                    UIKeyCommand(
                        title: String(localized: "Previous Timeline"),
                        action: #selector(RootController.macMenuPreviousTimeline(_:)),
                        input: "[",
                        modifierFlags: .command,
                    ),
                    UIKeyCommand(
                        title: String(localized: "Next Timeline"),
                        action: #selector(RootController.macMenuNextTimeline(_:)),
                        input: "]",
                        modifierFlags: .command,
                    ),
                    UIKeyCommand(
                        title: NSLocalizedString("Refresh", comment: "Button to refresh current content"),
                        action: #selector(RootController.macMenuRefresh(_:)),
                        input: "r",
                        modifierFlags: .command,
                    ),
                ],
            )
            builder.insertChild(feedMenu, atStartOfMenu: .view)
            builder.insertChild(navigationMenu, atStartOfMenu: .view)
        }
    #endif
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _: UNUserNotificationCenter,
        willPresent _: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void,
    ) {
        completionHandler(.banner)
    }
}

extension AppDelegate {
    func prepareAppTasks() {
        prepareAppTaskForNotifications()
    }

    private func prepareAppTaskForNotifications() {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: AppTask.fetchNotifications.rawValue,
            using: AppTask.queue,
        ) { task in
            AppTask.scheduleFetchNotifications()
            AppTask.handleFetchNotifications(task: task as! BGAppRefreshTask)
        }
        AppTask.scheduleFetchNotifications()
    }
}
