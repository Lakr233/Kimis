//
//  UIViewController.swift
//  mTale
//
//  Created by Lakr Aream on 2022/3/31.
//

import UIKit

/// A surface that owns its own keyboard focus (including taps handled by UIKit controls).
protocol KeepsKeyboardOnTap: AnyObject {}

extension UIViewController {
    func platformSetup() {
        view.clipsToBounds = false
        view.backgroundColor = .platformBackground
        popoverPresentationController?.backgroundColor = .platformBackground
        hideKeyboardWhenTappedAround()
    }

    func presentSheetToMainWindow() {
        prepareModalSheet()
        UIWindow.topController?.present(self, animated: true, completion: nil)
    }

    func prepareModalSheet(style: UIModalPresentationStyle? = nil, preferredSize: CGSize? = CGSize(width: 720, height: 480)) {
        modalTransitionStyle = .coverVertical
        if let style {
            modalPresentationStyle = style
        } else {
            modalPresentationStyle = .fullScreen
        }
        if let preferredSize {
            preferredContentSize = preferredSize
        }
        isModalInPresentation = true
    }

    func hideKeyboardWhenTappedAround() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(UIViewController.dismissKeyboardFromTap(_:)))
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
    }

    @objc private func dismissKeyboardFromTap(_ tap: UITapGestureRecognizer) {
        var target = view.hitTest(tap.location(in: view), with: nil)
        while let hit = target {
            if hit is KeepsKeyboardOnTap || hit is UISearchBar { return }
            if hit is UINavigationBar {
                let top = (hit.parentViewController as? UINavigationController)?.topViewController
                    ?? (self as? UINavigationController)?.topViewController
                    ?? (self as? LLNavController)?.associatedNavigationController.topViewController
                if top?.navigationItem.searchController != nil {
                    return
                }
            }
            if hit === view { break }
            target = hit.superview
        }
        view.endEditing(true)
    }

    var topBarHeight: CGFloat {
        view.safeAreaInsets.top
    }

    func present(next: UIViewController) {
        guard let presenter = topMostController else { return }
        if let navigator = presenter.navigationController,
           !(next is UINavigationController),
           !(next is UIAlertController),
           !(next is UIActivityViewController)
        {
            CATransaction.begin()
            navigator.pushViewController(next, animated: true)
            CATransaction.commit()
        } else {
            presenter.present(next, animated: true, completion: nil)
        }
    }

    var topMostController: UIViewController? {
        var result: UIViewController? = self
        while true {
            if let next = result?.presentedViewController,
               !next.isBeingDismissed,
               next as? UISearchController == nil
            {
                result = next
                continue
            }
            if let tabBar = result as? UITabBarController,
               let next = tabBar.selectedViewController
            {
                result = next
                continue
            }
            if let split = result as? UISplitViewController,
               let next = split.viewControllers.last
            {
                result = next
                continue
            }
            if let navigator = result as? UINavigationController,
               let next = navigator.viewControllers.last
            {
                result = next
                continue
            }
            if let target = result as? LLSplitController {
                result = target.leftController
                continue
            }
            if let target = result as? LLNavController {
                result = target.associatedNavigationController
                continue
            }
            if let target = result as? RootController,
               let newTarget = target.controller
            {
                result = newTarget
                continue
            }
            if let target = result as? SideBarController {
                result = target.contentController
                continue
            }
            break
        }
        return result
    }
}
