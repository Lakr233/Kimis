//
//  NotificationCell+Main.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/30.
//

import Combine
import UIKit

extension NotificationCell {
    class MainCell: NotificationCell {
        static let titleLineLimit: Int = 2
        static let descriptionLineLimit: Int = 12

        let actionView = UIImageView()
        let reactionLabel = UILabel()
        let reactionImageView = MKImageView()
        let unreadTintView = UIView()
        let avatarView = AvatarView()
        let avatarButton = UIButton()
        let titleTextView = TextView(editable: false, selectable: false, disableLink: false)
        let mainTextView = TextView(editable: false, selectable: false, disableLink: false)
        let footerTextView = TextView(editable: false, selectable: false, disableLink: false)

        private let compactLabel = UILabel()

        override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
            super.init(style: style, reuseIdentifier: reuseIdentifier)

            actionView.contentMode = .scaleAspectFit
            actionView.tintColor = .accent
            reactionLabel.font = .systemFont(ofSize: 64)
            reactionLabel.numberOfLines = 1
            reactionLabel.minimumScaleFactor = 0.001
            reactionLabel.adjustsFontSizeToFitWidth = true
            reactionLabel.textAlignment = .center
            reactionImageView.contentMode = .scaleAspectFit
            reactionImageView.layer.cornerRadius = 2

            actionView.isHidden = true
            reactionLabel.isHidden = true
            reactionImageView.isHidden = true

            titleTextView.textContainer.maximumNumberOfLines = Self.titleLineLimit
            mainTextView.textContainer.maximumNumberOfLines = Self.descriptionLineLimit

            compactLabel.numberOfLines = 1
            compactLabel.lineBreakMode = .byTruncatingTail
            compactLabel.textColor = .systemBlackAndWhite
            compactLabel.isHidden = true

            avatarButton.addTarget(self, action: #selector(avatarButtonTapped), for: .touchUpInside)

            unreadTintView.backgroundColor = .systemPink

            let views: [UIView] = [
                actionView, reactionImageView, reactionLabel,
                avatarView, avatarButton, titleTextView,
                mainTextView, footerTextView, compactLabel,
                unreadTintView,
            ]
            container.addSubviews(views)
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if let get = context?.snapshot, let snapshot = get as? Snapshot {
                actionView.frame = snapshot.actionViewRect
                reactionImageView.frame = actionView.frame
                reactionLabel.frame = actionView.frame
                avatarView.frame = snapshot.avatarViewRect
                avatarButton.frame = avatarView.frame
                titleTextView.frame = snapshot.titleTextViewRect
                mainTextView.frame = snapshot.mainTextViewRect
                compactLabel.frame = snapshot.mainTextViewRect
                footerTextView.frame = snapshot.footerTextViewRect
                unreadTintView.frame = snapshot.unreadTintViewRect
            } else {
                assert(context?.snapshot == nil)
                actionView.frame = .zero
                avatarView.frame = .zero
                avatarButton.frame = .zero
                titleTextView.frame = .zero
                mainTextView.frame = .zero
                compactLabel.frame = .zero
                footerTextView.frame = .zero
                unreadTintView.frame = .zero
            }

            unreadTintView.layer.cornerRadius = unreadTintView.frame.width / 2
        }

        override func prepareForReuse() {
            super.prepareForReuse()
            unreadTintView.isHidden = true
            actionView.image = nil
            reactionLabel.text = ""
            reactionImageView.loadImage(with: nil)
            avatarView.loadImage(with: nil)
            titleTextView.attributedText = nil
            mainTextView.attributedText = nil
            footerTextView.attributedText = nil
            compactLabel.text = nil
            compactLabel.accessibilityLabel = nil
            compactLabel.isHidden = true
            actionView.isHidden = true
            reactionLabel.isHidden = true
            reactionImageView.isHidden = true
        }

        override func load(_ context: NotificationCell.Context) {
            super.load(context)

            unreadTintView.isHidden = context.read

            if let snapshot = context.snapshot as? Snapshot {
                let compact = snapshot.compactLine
                compactLabel.isHidden = compact == nil
                titleTextView.isHidden = compact != nil
                mainTextView.isHidden = compact != nil
                footerTextView.isHidden = compact != nil
                if let compact {
                    compactLabel.font = compact.font
                    compactLabel.text = "\(compact.emoji) \(compact.text)"
                    compactLabel.accessibilityLabel = compact.text
                    avatarView.loadImage(with: nil)
                    reactionImageView.loadImage(with: nil)
                    avatarView.isHidden = true
                    avatarButton.isHidden = true
                    actionView.isHidden = true
                    reactionLabel.isHidden = true
                    reactionImageView.isHidden = true
                    return
                }

                avatarView.loadImage(with: snapshot.avatarImage)
                titleTextView.attributedText = snapshot.titleText
                mainTextView.attributedText = snapshot.mainText
                footerTextView.attributedText = snapshot.footerText
                avatarView.isHidden = snapshot.avatarViewRect.isEmpty
                avatarButton.isHidden = avatarView.isHidden || context.notification?.actorId == nil

                actionView.image = snapshot.actionImage
                actionView.isHidden = false
                reactionLabel.isHidden = true
                reactionImageView.isHidden = true
                if context.notification?.type == .reaction, let reaction = context.notification?.reaction, !reaction.isEmpty {
                    if reaction.hasPrefix(":"), reaction.hasSuffix(":") {
                        let name = String(reaction.dropFirst().dropLast())
                        if let url = source?.host
                            .appendingPathComponent("emoji")
                            .appendingPathComponent(name)
                            .appendingPathExtension("webp")
                        {
                            reactionImageView.loadImage(with: .init(url: url))
                            reactionImageView.isHidden = false
                            actionView.isHidden = true
                        }
                    } else {
                        reactionLabel.text = reaction
                        reactionLabel.isHidden = false
                        actionView.isHidden = true
                    }
                }
            }
        }

        @objc func avatarButtonTapped() {
            avatarView.puddingAnimate()
            if let userId = context?.notification?.actorId {
                ControllerRouting.pushing(tag: .user, referencer: self, associatedData: userId)
            }
        }
    }
}

extension NotificationCell.MainCell {
    class Snapshot: AnySnapshot {
        struct CompactLine: Hashable {
            let emoji: String
            let text: String
            let font: UIFont
        }

        var id: UUID = .init()

        var renderHint: Any?

        var width: CGFloat = 0
        var height: CGFloat = 0

        var actionImage: UIImage?
        var actionViewRect: CGRect = .zero
        var avatarImage: MKImageView.Request?
        var avatarViewRect: CGRect = .zero
        var titleText: NSMutableAttributedString = .init()
        var titleTextViewRect: CGRect = .zero
        var mainText: NSMutableAttributedString = .init()
        var mainTextViewRect: CGRect = .zero
        var footerText: NSMutableAttributedString = .init()
        var footerTextViewRect: CGRect = .zero
        var unreadTintViewRect: CGRect = .zero
        var compactLine: CompactLine?

        func hash(into hasher: inout Hasher) {
            hasher.combine(width)
            hasher.combine(height)
            hasher.combine(actionImage)
            hasher.combine(actionViewRect)
            hasher.combine(avatarImage)
            hasher.combine(avatarViewRect)
            hasher.combine(titleText)
            hasher.combine(titleTextViewRect)
            hasher.combine(mainText)
            hasher.combine(mainTextViewRect)
            hasher.combine(footerText)
            hasher.combine(footerTextViewRect)
            hasher.combine(unreadTintViewRect)
            hasher.combine(compactLine)
        }
    }
}

extension NotificationCell.MainCell.Snapshot {
    struct RenderHint {
        let row: RemoteNotification.ListRow
        weak var source: Source?
        let contentSizeCategory: UIContentSizeCategory
    }

    convenience init(
        usingWidth width: CGFloat,
        rendering row: RemoteNotification.ListRow,
        source: Source?,
        contentSizeCategory: UIContentSizeCategory,
    ) {
        self.init()
        renderHint = RenderHint(row: row, source: source, contentSizeCategory: contentSizeCategory)
        render(usingWidth: width)
    }

    func render(usingWidth width: CGFloat) {
        prepareForRender()
        defer { afterRender() }

        guard let hint = renderHint as? RenderHint else {
            assertionFailure()
            return
        }

        let source = hint.source
        let notification = hint.row.leading

        let padding = IH.preferredPadding(usingWidth: width)
        let tintSize = CGSize(width: 24, height: 24)
        let avatarR = NotePreview.defaultAvatarSize + IH.preferredAvatarSizeOffset(usingWidth: width)
        let avatarSize = CGSize(width: avatarR, height: avatarR)
        let horizontalSpacing: CGFloat = 8
        let verticalSpacing: CGFloat = 8
        let unreadSize: CGFloat = 12
        let user = notification.actor(in: source)

        // Preserve client groups and actor-backed rows even when the actor isn't cached.
        if hint.row.count == 1, notification.actorId == nil, user == nil {
            let text = hint.row.messageLines
                .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
                .filter { !$0.isEmpty }
                .joined(separator: " / ")
            let baseSize = CGFloat(AppConfig.current.defaultNoteFontSize) + IH.preferredFontSizeOffset(usingWidth: width)
            let font = UIFontMetrics(forTextStyle: .body).scaledFont(
                for: .systemFont(ofSize: baseSize),
                compatibleWith: UITraitCollection(preferredContentSizeCategory: hint.contentSizeCategory),
            )
            compactLine = CompactLine(emoji: notification.type.compactEmoji, text: text, font: font)
            mainTextViewRect = CGRect(
                x: padding,
                y: padding,
                width: max(0, width - 2 * padding - horizontalSpacing - unreadSize),
                height: max(tintSize.height, ceil(font.lineHeight)),
            )
            unreadTintViewRect = CGRect(
                x: width - padding - unreadSize,
                y: mainTextViewRect.midY - unreadSize / 2,
                width: unreadSize,
                height: unreadSize,
            )
            self.width = width
            height = mainTextViewRect.maxY + padding
            return
        }

        let textParser: TextParser = {
            let parser = TextParser()
            parser.source = source
            parser.options.fontSizeOffset = IH.preferredFontSizeOffset(usingWidth: width)
            parser.options.compactPreview = true
            parser.paragraphStyle.lineSpacing = IH.preferredParagraphStyleLineSpacing
            parser.paragraphStyle.paragraphSpacing = 2
            return parser
        }()

        let actionImage = notification.type.tintIcon ?? UIImage(systemName: "heart")
        let actionImageRect = CGRect(
            x: padding,
            y: padding,
            width: tintSize.width,
            height: tintSize.height,
        )

        let contentAlignment = actionImageRect.maxX + horizontalSpacing
        let contentWidth = width - padding - contentAlignment
        var contentStart: CGFloat = padding

        var avatarImage: MKImageView.Request?
        var avatarViewRect: CGRect = .zero
        var titleText: NSMutableAttributedString = .init()
        var titleViewRect: CGRect = .zero
        if let user {
            avatarImage = MKImageView.Request(
                url: user.avatarUrl,
                blurHash: user.avatarBlurHash,
                sensitive: false,
            )
            avatarViewRect = CGRect(
                x: contentAlignment,
                y: actionImageRect.minX,
                width: avatarSize.width,
                height: avatarSize.height,
            )
            let titleWidth = contentWidth - avatarViewRect.width - horizontalSpacing

            titleText = textParser.compileUserHeader(with: user, lineBreak: true)
            let titleHeight = titleText.measureHeight(
                usingWidth: titleWidth,
                lineLimit: NotificationCell.MainCell.titleLineLimit,
            )

            if titleHeight > avatarViewRect.height {
                titleViewRect = CGRect(
                    x: avatarViewRect.maxX + horizontalSpacing,
                    y: avatarViewRect.minY,
                    width: titleWidth,
                    height: titleHeight,
                )
                avatarViewRect = CGRect(
                    x: avatarViewRect.minX,
                    y: avatarViewRect.minY + (titleViewRect.height - avatarViewRect.height) / 2,
                    width: avatarViewRect.size.width,
                    height: avatarViewRect.size.height,
                )
            } else {
                titleViewRect = CGRect(
                    x: avatarViewRect.maxX + horizontalSpacing,
                    y: avatarViewRect.midY - titleHeight / 2,
                    width: titleWidth,
                    height: titleHeight,
                )
            }
            contentStart = max(avatarViewRect.maxY, titleViewRect.maxY) + verticalSpacing
        }

        let plain = hint.row.messageLines
        let mainText = textParser.connect(strings: [
            NSMutableAttributedString(string: plain.joined(separator: "\n")),
            notification.notePreview(in: source, parser: textParser),
        ], separator: "\n")
        // Supplemental strings are literal: never run them through MFM, URL or emoji linkification.
        textParser.attributeFullFill(mainText)
        let mainTextHeigh = mainText
            .measureHeight(usingWidth: contentWidth, lineLimit: NotificationCell.MainCell.descriptionLineLimit)
        let mainTextRect = CGRect(
            x: contentAlignment,
            y: contentStart,
            width: contentWidth,
            height: mainTextHeigh,
        )

        let footerText = textParser.compileDateFooter(withDate: notification.createdAt)
        let footerTextHeight = footerText
            .measureHeight(usingWidth: contentWidth)
        let footerTextRect = CGRect(
            x: contentAlignment,
            y: mainTextRect.maxY + verticalSpacing,
            width: contentWidth,
            height: footerTextHeight,
        )

        let unreadTintViewRect = CGRect(
            x: actionImageRect.center.x - unreadSize / 2,
            y: actionImageRect.maxY + verticalSpacing,
            width: unreadSize,
            height: unreadSize,
        )

        let cellHeight = max(footerTextRect.maxY, actionImageRect.maxY) + padding

        self.width = width
        height = cellHeight
        self.actionImage = actionImage
        actionViewRect = actionImageRect
        self.avatarImage = avatarImage
        self.avatarViewRect = avatarViewRect
        self.titleText = titleText
        titleTextViewRect = titleViewRect
        self.mainText = mainText
        mainTextViewRect = mainTextRect
        self.footerText = footerText
        footerTextViewRect = footerTextRect
        self.unreadTintViewRect = unreadTintViewRect
    }

    func invalidate() {
        width = 0
        height = 0
        actionImage = nil
        actionViewRect = .zero
        avatarImage = nil
        avatarViewRect = .zero
        titleText = .init()
        titleTextViewRect = .zero
        mainText = .init()
        mainTextViewRect = .zero
        footerText = .init()
        footerTextViewRect = .zero
        unreadTintViewRect = .zero
        compactLine = nil
    }
}
