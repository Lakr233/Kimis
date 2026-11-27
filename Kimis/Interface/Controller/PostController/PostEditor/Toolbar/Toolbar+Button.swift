//
//  Toolbar+Button.swift
//  Kimis
//
//  Created by Lakr Aream on 2023/1/10.
//

import UIKit

extension PostEditorToolbarView {
    static let toolItemSize: CGFloat = 22
    static let spacing: CGFloat = 16
    static let preferredHeight: CGFloat = toolItemSize + spacing * 2

    class ToolItemButton: UIButton {
        typealias PostEditAction = (
            _ post: Post,
            _ anchor: UIView,
        ) -> Void

        struct MenuItem {
            let icon: UIImage?
            let text: String
            let action: PostEditAction

            init(icon: UIImage? = nil, text: String = "", action: @escaping PostEditorToolbarView.ToolItemButton.PostEditAction) {
                self.icon = icon
                self.text = text
                self.action = action
            }
        }

        let post: Post

        let toolMenu: [MenuItem]
        let toolIcon: (Post) -> (UIImage)
        let toolEnabled: (Post) -> (Bool)

        init(
            post: Post,
            toolMenu: [MenuItem?],
            accessibilityLabel: String? = nil,
            toolIcon: @escaping (Post) -> (UIImage),
            toolEnabled: @escaping (Post) -> Bool,
        ) {
            self.post = post
            self.toolMenu = toolMenu.compactMap(\.self)
            self.toolIcon = toolIcon
            self.toolEnabled = toolEnabled

            super.init(frame: .zero)

            imageView?.contentMode = .scaleAspectFit
            self.accessibilityLabel = accessibilityLabel ?? self.toolMenu.first.flatMap { $0.text.isEmpty ? nil : $0.text }
            let menuItems = self.toolMenu.filter { !$0.text.isEmpty }
            if !menuItems.isEmpty {
                menu = UIMenu(children: menuItems.map { menuItem in
                    UIAction(title: menuItem.text, image: menuItem.icon) { [weak self] _ in
                        guard let self else { return }
                        menuItem.action(post, self)
                        isEnabled = self.toolEnabled(post)
                    }
                })
            }
            showsMenuAsPrimaryAction = menuItems.count > 1
            if self.toolMenu.count == 1 {
                addTarget(self, action: #selector(buttonTapped), for: .touchUpInside)
            }

            updateAppearance()
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func updateAppearance() {
            setImage(toolIcon(post), for: .normal)
            isEnabled = toolEnabled(post)
        }

        @objc func buttonTapped() {
            guard let item = toolMenu.first else { return }
            HapticGenerator.make(.selectionChanged)
            item.action(post, self)
        }
    }
}
