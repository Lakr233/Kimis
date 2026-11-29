//
//  UserViewController+ProfileButton.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/29.
//

import Source
import UIKit

private let buttonHorizontalInset = CGFloat(10)

extension UserViewController.ProfileView {
    class ProfileButton: UIView {
        weak var source: Source? = Account.shared.source

        var profile: UserProfile? { didSet {
            updateDataSource()
            setNeedsLayout()
        } }

        init() {
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError()
        }

        var buttonViews: [ActionButton] = []

        func updateDataSource() {
            removeSubviews()
            buttonViews.removeAll()
            guard let profile, let source else { return }
            buttonViews = Self.buttons
                .filter { $0.qualification(source, profile) }
                .map { ActionButton(describingAction: $0, source: source, profile: profile) }
                + [ActionButtonForMore(source: source, profile: profile)]
            addSubviews(buttonViews)

            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()

            let this = self
            let bounds = this.bounds

            let spacing: CGFloat = buttonHorizontalInset
            var anchor: CGFloat = bounds.width
            let buttonHeight: CGFloat = bounds.height - buttonHorizontalInset

            // layout from right to left
            for button in buttonViews {
                var width: CGFloat = 120
                if let text = button.button.titleLabel?.attributedText {
                    width = text.measureWidth() + buttonHorizontalInset * 2
                }
                button.frame = CGRect(
                    x: anchor - width,
                    y: bounds.maxY - buttonHeight,
                    width: width,
                    height: buttonHeight,
                )
                anchor -= (button.frame.width + spacing)
            }
        }
    }
}

extension UserViewController.ProfileView.ProfileButton {
    struct ProgressHandler {
        let startAnimate: () -> Void
        let stopAnimate: () -> Void
    }

    struct ButtonDescriber {
        let title: String
        let action: (_ source: Source?, _ profile: UserProfile, _ referencedView: UIView?, _ progress: ProgressHandler) -> Void
        let qualification: (_ source: Source?, _ profile: UserProfile) -> Bool
    }

    // there is no need to call stop animate since the reload is in progress!
    static let buttons: [ButtonDescriber] = [
        //        .init(title: "Edit Profile") { _, _, view, _ in
//            let editor = ProfileEditorController()
//            view?.parentViewController?.present(next: editor)
//        } qualification: { source, profile in
//            source?.user.userId == profile.userId
//        },

        // 三选一
        .init(title: NSLocalizedString("Requested", comment: "Profile button label when a follow request is pending approval")) { source, profile, referencedView, progress in
            presentConfirmation(message: NSLocalizedString("Cancel follow request?", comment: "Confirmation prompt to cancel an outgoing follow request"), onConfim: {
                progress.startAnimate()
                DispatchQueue.global().async {
                    source?.req.requestFollowCancel(userId: profile.userId)
                    UserViewController.reload(userId: profile.userId)
                }
            }, refView: referencedView)
        } qualification: { _, profile in
            profile.hasPendingFollowRequestFromYou
        },
        .init(title: NSLocalizedString("Following", comment: "Profile button label and list title for accounts being followed"), action: { source, profile, referencedView, progress in
            presentConfirmation(message: NSLocalizedString("Unfollow this user?", comment: "Confirmation prompt before unfollowing a user"), onConfim: {
                progress.startAnimate()
                DispatchQueue.global().async {
                    source?.req.requestFollowDelete(userId: profile.userId)
                    UserViewController.reload(userId: profile.userId)
                }
            }, refView: referencedView)
        }, qualification: { source, profile in
            source?.user.userId != profile.userId &&
                profile.isFollowing
        }),
        .init(title: NSLocalizedString("Follow", comment: "Profile button to follow a user"), action: { source, profile, _, progress in
            progress.startAnimate()
            DispatchQueue.global().async {
                source?.req.requestFollow(userId: profile.userId)
                UserViewController.reload(userId: profile.userId)
            }
        }, qualification: { source, profile in
            source?.user.userId != profile.userId
                && !profile.isFollowing
                && !profile.hasPendingFollowRequestFromYou
        }),

        .init(title: NSLocalizedString("Accept", comment: "Profile button to accept an incoming follow request")) { source, profile, referencedView, progress in
            presentConfirmation(message: NSLocalizedString("Accept this follower?", comment: "Confirmation prompt to approve an incoming follow request"), onConfim: {
                progress.startAnimate()
                DispatchQueue.global().async {
                    source?.req.requestFollowerApprove(userId: profile.userId)
                    UserViewController.reload(userId: profile.userId)
                }
            }, refView: referencedView)
        } qualification: { _, profile in
            profile.hasPendingFollowRequestToYou
        },
    ]
}

extension UserViewController.ProfileView.ProfileButton {
    class ActionButton: UIView {
        let action: ButtonDescriber
        weak var source: Source?
        weak var profile: UserProfile?

        var progress: ProgressHandler!
        let button = UIButton()
        let indicator = UIActivityIndicatorView()

        init(describingAction action: ButtonDescriber, source: Source, profile: UserProfile) {
            self.action = action
            self.source = source
            self.profile = profile

            super.init(frame: .zero)

            addSubview(button)
            addSubview(indicator)

            progress = .init(startAnimate: { [weak self] in
                self?.button.isHidden = true
                self?.button.isUserInteractionEnabled = false
                self?.indicator.isHidden = false
                self?.indicator.startAnimating()
            }, stopAnimate: { [weak self] in
                self?.button.isHidden = false
                self?.button.isUserInteractionEnabled = true
                self?.indicator.isHidden = true
                self?.indicator.stopAnimating()
            })
            progress.stopAnimate()

            button.titleLabel?.textAlignment = .center
            button.titleLabel?.font = UIFont.systemFont(ofSize: 14, weight: .medium)
            button.titleLabel?.textColor = .systemWhiteAndBlack
            button.titleLabel?.minimumScaleFactor = 0.5
            button.titleLabel?.numberOfLines = 1
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            button.imageView?.contentMode = .scaleAspectFit

            button.setTitleColor(.systemBlackAndWhite, for: .normal)
            button.tintColor = .systemBlackAndWhite

            button.setTitle(action.title, for: .normal)

            backgroundColor = .separator.withAlphaComponent(0.5)

            button.addTarget(self, action: #selector(tapped), for: .touchUpInside)

            button.snp.makeConstraints { make in
                make.edges.equalToSuperview()
                    .inset(UIEdgeInsets(horizontal: buttonHorizontalInset, vertical: 0))
            }
            indicator.snp.makeConstraints { make in
                make.center.equalToSuperview()
            }
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            layer.cornerRadius = 6 // bounds.height / 2
        }

        @objc func tapped() {
            puddingAnimate()
            guard let source, let profile else { return }
            action.action(source, profile, self, progress)
        }
    }

    class ActionButtonForMore: ActionButton, UIContextMenuInteractionDelegate {
        struct UserMenuAction {
            let title: (_ source: Source, _ profile: UserProfile) -> (String)
            let image: String
            let attributes: UIMenuElement.Attributes
            let action: (_ source: Source, _ profile: UserProfile, _ anchor: UIView) -> Void
            let qualification: (_ source: Source, _ profile: UserProfile) -> Bool

            init(title: String, image: String, attributes: UIMenuElement.Attributes = [], action: @escaping (Source, UserProfile, UIView) -> Void, qualification: @escaping (Source, UserProfile) -> Bool) {
                self.init(
                    title: { _, _ in title },
                    image: image,
                    attributes: attributes,
                    action: action,
                    qualification: qualification,
                )
            }

            init(title: @escaping (_ source: Source, _ profile: UserProfile) -> (String), image: String, attributes: UIMenuElement.Attributes = [], action: @escaping (Source, UserProfile, UIView) -> Void, qualification: @escaping (Source, UserProfile) -> Bool) {
                self.title = title
                self.image = image
                self.attributes = attributes
                self.action = action
                self.qualification = qualification
            }
        }

        static let menu: [[UserMenuAction]] = [
            [
                UserMenuAction(title: NSLocalizedString("Refresh", comment: "Menu action to refresh user profile"), image: "arrow.clockwise", action: { source, profile, _ in
                    if profile.absoluteUsername.lowercased() == source.user.absoluteUsername.lowercased() {
                        presentMessage(NSLocalizedString("Updating Account Info…", comment: "Status toast while refreshing current account info"))
                        DispatchQueue.global().async {
                            source.populateUserInfo(forceUpdate: true)
                            presentMessage(NSLocalizedString("Account Info Updated", comment: "Status toast after refreshing current account info"))
                        }
                    } else {
                        UserViewController.reload(userId: profile.userId)
                    }
                }, qualification: { _, _ in true }),
            ],
            [
                UserMenuAction(
                    title: { _, profile in
                        String.localizedStringWithFormat(
                            NSLocalizedString("Notes: %lld", comment: "Profile menu item showing user's total note count"),
                            Int64(profile.notesCount),
                        )
                    }, image: "number", action: { _, profile, _ in
                        presentMessage(
                            String.localizedStringWithFormat(
                                NSLocalizedString("%lld notes", comment: "Pluralized count of notes"),
                                Int64(profile.notesCount),
                            ),
                        )
                    }, qualification: { _, _ in true },
                ),
                UserMenuAction(
                    title: { _, profile in
                        String.localizedStringWithFormat(
                            NSLocalizedString("Following: %lld", comment: "Profile menu item showing how many users this profile follows"),
                            Int64(profile.followingCount),
                        )
                    }, image: "person", action: { _, profile, anchor in
                        let controller = FollowingController(userId: profile.userId)
                        anchor.parentViewController?.present(next: controller)
                    }, qualification: { _, _ in true },
                ),
                UserMenuAction(
                    title: { _, profile in
                        String.localizedStringWithFormat(
                            NSLocalizedString("Followers: %lld", comment: "Profile menu item showing how many followers this profile has"),
                            Int64(profile.followersCount),
                        )
                    }, image: "person", action: { _, profile, anchor in
                        let controller = FollowerController(userId: profile.userId)
                        anchor.parentViewController?.present(next: controller)
                    }, qualification: { _, _ in true },
                ),
            ],
            [
                UserMenuAction(title: NSLocalizedString("Copy Name", comment: "Menu action to copy user's display name"), image: "doc.on.doc") { _, profile, _ in
                    UIPasteboard.general.string = profile.name
                    presentMessage(NSLocalizedString("Copied", comment: "Toast message shown after copying text to clipboard"))
                } qualification: { _, _ in
                    true
                },
                UserMenuAction(title: NSLocalizedString("Copy Username", comment: "Menu action to copy user's @handle"), image: "doc.on.doc") { _, profile, _ in
                    UIPasteboard.general.string = profile.absoluteUsername
                    presentMessage(NSLocalizedString("Copied", comment: "Toast message shown after copying text to clipboard"))
                } qualification: { _, _ in
                    true
                },
                UserMenuAction(title: NSLocalizedString("Copy Bio", comment: "Menu action to copy user's profile bio"), image: "doc.on.doc") { _, profile, _ in
                    UIPasteboard.general.string = profile.description
                    presentMessage(NSLocalizedString("Copied", comment: "Toast message shown after copying text to clipboard"))
                } qualification: { _, _ in
                    true
                },
                UserMenuAction(title: NSLocalizedString("Open in Browser", comment: "Menu or share action to open note or profile in browser"), image: "safari") { source, profile, _ in
                    UIApplication.shared.open(source.host.appendingPathComponent(profile.absoluteUsername))
                } qualification: { _, _ in
                    true
                },
            ],
            [
                UserMenuAction(title: NSLocalizedString("Block", comment: "Action to block a user"), image: "hand.raised", attributes: [.destructive]) { source, profile, anchor in
                    let name = TextParser().trimToPlainText(from: profile.name)
                    let alert = UIAlertController(
                        title: "⚠️",
                        message: String.localizedStringWithFormat(
                            NSLocalizedString("Are you sure you want to block %@?", comment: "Confirmation prompt before blocking a user; %@ is the user's name"),
                            name,
                        ),
                        preferredStyle: .alert,
                    )
                    alert.addAction(UIAlertAction(title: NSLocalizedString("Block", comment: "Action to block a user"), style: .destructive, handler: { _ in
                        let progress = UIAlertController(title: "⏳", message: NSLocalizedString("Sending request…", comment: "Progress alert while sending an API request"), preferredStyle: .alert)
                        anchor.parentViewController?.present(progress, animated: true)
                        DispatchQueue.global().async {
                            defer { withMainActor {
                                progress.dismiss(animated: true)
                                UserViewController.reload(userId: profile.userId)
                            }}
                            let ret = source.req.requestForBlockUser(userId: profile.userId)
                        }
                    }))
                    alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Generic cancel button"), style: .cancel))
                    anchor.parentViewController?.present(alert, animated: true)
                } qualification: { source, profile in
                    !profile.isBlocking && profile.absoluteUsername.lowercased() != source.user.absoluteUsername.lowercased()
                },
                UserMenuAction(title: NSLocalizedString("Unblock", comment: "Action to unblock a user"), image: "lock.slash", attributes: [.destructive]) { source, profile, anchor in
                    let name = TextParser().trimToPlainText(from: profile.name)
                    let alert = UIAlertController(
                        title: "⚠️",
                        message: String.localizedStringWithFormat(
                            NSLocalizedString("Are you sure you want to unblock %@?", comment: "Confirmation prompt before unblocking a user; %@ is the user's name"),
                            name,
                        ),
                        preferredStyle: .alert,
                    )
                    alert.addAction(UIAlertAction(title: NSLocalizedString("Unblock", comment: "Action to unblock a user"), style: .destructive, handler: { _ in
                        let progress = UIAlertController(title: "⏳", message: NSLocalizedString("Sending request…", comment: "Progress alert while sending an API request"), preferredStyle: .alert)
                        anchor.parentViewController?.present(progress, animated: true)
                        DispatchQueue.global().async {
                            defer { withMainActor {
                                progress.dismiss(animated: true)
                                UserViewController.reload(userId: profile.userId)
                            }}
                            let ret = source.req.requestForUnblockUser(userId: profile.userId)
                        }
                    }))
                    alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Generic cancel button"), style: .cancel))
                    anchor.parentViewController?.present(alert, animated: true)
                } qualification: { source, profile in
                    profile.isBlocking && profile.absoluteUsername.lowercased() != source.user.absoluteUsername.lowercased()
                },
                UserMenuAction(title: NSLocalizedString("Remove Follower", comment: "Menu action to remove someone from your followers"), image: "star.slash", attributes: [.destructive]) { source, profile, anchor in
                    let name = TextParser().trimToPlainText(from: profile.name)
                    let alert = UIAlertController(
                        title: "⚠️",
                        message: String.localizedStringWithFormat(
                            NSLocalizedString("Are you sure you want to remove %@?", comment: "Confirmation prompt before removing a follower; %@ is the user's name"),
                            name,
                        ),
                        preferredStyle: .alert,
                    )
                    alert.addAction(UIAlertAction(title: NSLocalizedString("Remove", comment: "Destructive confirm button to remove an item or follower"), style: .destructive, handler: { _ in
                        let progress = UIAlertController(title: "⏳", message: NSLocalizedString("Sending request…", comment: "Progress alert while sending an API request"), preferredStyle: .alert)
                        anchor.parentViewController?.present(progress, animated: true)
                        DispatchQueue.global().async {
                            defer { withMainActor {
                                progress.dismiss(animated: true)
                                UserViewController.reload(userId: profile.userId)
                            }}
                            source.req.requestFollowerInvalidate(userId: profile.userId)
                        }
                    }))
                    alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Generic cancel button"), style: .cancel))
                    anchor.parentViewController?.present(alert, animated: true)
                } qualification: { source, profile in
                    profile.isFollowed && profile.absoluteUsername.lowercased() != source.user.absoluteUsername.lowercased()
                },
                UserMenuAction(title: NSLocalizedString("Report", comment: "Action to report a user or note"), image: "exclamationmark.bubble", attributes: [.destructive]) { source, profile, anchor in
                    let name = TextParser().trimToPlainText(from: profile.name)
                    let alert = UIAlertController(
                        title: "⚠️",
                        message: String.localizedStringWithFormat(
                            NSLocalizedString("Are you sure you want to report %@?", comment: "Confirmation prompt before reporting a user; %@ is the user's name"),
                            name,
                        ),
                        preferredStyle: .alert,
                    )
                    alert.addAction(UIAlertAction(title: NSLocalizedString("Report", comment: "Action to report a user or note"), style: .destructive, handler: { _ in
                        let progress = UIAlertController(title: "⏳", message: NSLocalizedString("Sending request…", comment: "Progress alert while sending an API request"), preferredStyle: .alert)
                        anchor.parentViewController?.present(progress, animated: true)
                        DispatchQueue.global().async {
                            defer { withMainActor {
                                progress.dismiss(animated: true)
                                UserViewController.reload(userId: profile.userId)
                            }}
                            source.req.requestReportUser(userId: profile.userId)
                        }
                    }))
                    alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Generic cancel button"), style: .cancel))
                    anchor.parentViewController?.present(alert, animated: true)
                } qualification: { source, profile in
                    profile.absoluteUsername.lowercased() != source.user.absoluteUsername.lowercased()
                },
            ],
        ]

        let previewAnchor = UIView()

        init(source: Source, profile: UserProfile) {
            let desc = ButtonDescriber(title: "...") { _, _, _, _ in } qualification: { _, _ in true }
            super.init(describingAction: desc, source: source, profile: profile)
            button.addTarget(self, action: #selector(moreButtonTapped), for: .touchUpInside)
            let interaction = UIContextMenuInteraction(delegate: self)
            button.addInteraction(interaction)
            addSubview(previewAnchor)
            bringSubviewToFront(button)
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            previewAnchor.frame = bounds
        }

        @objc func moreButtonTapped() {
            puddingAnimate()
            button.presentMenu()
        }

        func contextMenuInteraction(_: UIContextMenuInteraction, previewForHighlightingMenuWithConfiguration _: UIContextMenuConfiguration) -> UITargetedPreview? {
            let parameters = UIPreviewParameters()
            parameters.backgroundColor = .platformBackground
            parameters.visiblePath = UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 0, height: 0), cornerRadius: 0)
            let preview = UITargetedPreview(view: previewAnchor, parameters: parameters)
            return preview
        }

        func contextMenuInteraction(_: UIContextMenuInteraction, configurationForMenuAtLocation _: CGPoint) -> UIContextMenuConfiguration? {
            guard let source, let profile else { return nil }
            return .init(identifier: nil, previewProvider: nil) { _ in
                UIMenu(children: Self.menu.compactMap { menuSection in
                    let actions = menuSection
                        .filter { $0.qualification(source, profile) }
                        .map { desc in
                            UIAction(
                                title: desc.title(source, profile),
                                image: UIImage(systemName: desc.image),
                                attributes: desc.attributes,
                            ) { _ in
                                desc.action(source, profile, self)
                            }
                        }
                    guard !actions.isEmpty else { return nil }
                    return UIMenu(options: .displayInline, children: actions)
                })
            }
        }
    }
}
