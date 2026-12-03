//
//  SceneDelegate.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/14.
//

import AVFoundation
import UIKit

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    #if targetEnvironment(macCatalyst)
        private var macToolbar: MacWindowToolbar?
    #endif
    private var offersTimelineFirstFrameCover = false

    func takeTimelineFirstFrameCover() -> Bool {
        guard offersTimelineFirstFrameCover else { return false }
        offersTimelineFirstFrameCover = false
        return true
    }

    func scene(_ scene: UIScene, willConnectTo _: UISceneSession, options _: UIScene.ConnectionOptions) {
        // Use this method to optionally configure and attach the UIWindow `window` to the provided UIWindowScene `scene`.
        // If using a storyboard, the `window` property will automatically be initialized and attached to the scene.
        // This delegate does not imply the connecting scene or session are new (see `application:configurationForConnectingSceneSession` instead).
        guard let windowScene = (scene as? UIWindowScene) else { return }
        windowScene.sizeRestrictions?.minimumSize = CGSize(width: 500, height: 500)

        let window = UIWindow(windowScene: windowScene)
        // A scene that starts in setup must not cover its first feed after login.
        offersTimelineFirstFrameCover = AppConfig.current.introductionCompleted && !Account.shared.loginRequested
        let root = RootController()
        #if targetEnvironment(macCatalyst)
            let macToolbar = MacWindowToolbar(scene: windowScene, root: root)
            self.macToolbar = macToolbar
            root.macToolbar = macToolbar
        #endif
        window.rootViewController = root
        self.window = window
        window.makeKeyAndVisible()
    }

    func sceneDidBecomeActive(_: UIScene) {
        do {
            _ = try AVAudioSession.sharedInstance().setCategory(
                .playback,
                mode: .default,
                options: .mixWithOthers,
            )
        } catch {
            print(error.localizedDescription)
        }
    }
}
