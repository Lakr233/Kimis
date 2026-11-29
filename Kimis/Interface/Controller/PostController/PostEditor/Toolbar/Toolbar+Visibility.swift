//
//  Toolbar+Visibility.swift
//  Kimis
//
//  Created by Lakr Aream on 2023/1/10.
//

import UIKit

extension PostEditorToolbarView {
    func createButtonsForVisibility() -> [ToolItemButton] { [
        ToolItemButton(post: post, toolMenu: [
            .init(icon: .fluent(.globe_person_filled), text: NSLocalizedString("Public", comment: "Note visibility option: visible to everyone"), action: { post, _ in
                post.visibility = .public
            }),
            .init(icon: .fluent(.checkbox_person_filled), text: NSLocalizedString("Followers Only", comment: "Note visibility option: visible only to followers"), action: { post, _ in
                post.visibility = .followers
            }),
            .init(icon: .fluent(.home_person_filled), text: NSLocalizedString("Home", comment: "Misskey Home timeline name and Home visibility option"), action: { post, _ in
                post.visibility = .home
            }),
            // TODO: mail to target
        ], accessibilityLabel: NSLocalizedString("Post Visibility", comment: "Accessibility label for the note visibility menu"), toolIcon: { post in
            switch post.visibility {
            case .public: .fluent(.globe_person_filled)
            case .followers: .fluent(.checkbox_person_filled)
            case .home: .fluent(.home_person_filled)
            case .specified: .fluent(.person_mail_filled)
            }
        }, toolEnabled: { _ in
            true
        }),
    ] }
}
