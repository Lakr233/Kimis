//
//  NotificationCell+Main.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/30.
//

import SDWebImage
import UIKit

extension NotificationCell {
    class MainCell: NotificationCell {
        static let titleLineLimit: Int = 2
        static let descriptionLineLimit: Int = 12

        private let actionLabel = UILabel()
        private let reactionImageView = SDAnimatedImageView()
        private var customReactionURL: URL?
        let unreadTintView = UIView()
        let avatarView = AvatarView()
        let avatarButton = UIButton()
        let titleTextView = TextView(editable: false, selectable: false, disableLink: false)
        let mainTextView = TextView(editable: false, selectable: false, disableLink: false)
        let footerTextView = TextView(editable: false, selectable: false, disableLink: false)

        private let compactLabel = UILabel()

        override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
            super.init(style: style, reuseIdentifier: reuseIdentifier)

            actionLabel.numberOfLines = 1
            actionLabel.minimumScaleFactor = 0.5
            actionLabel.adjustsFontSizeToFitWidth = true
            actionLabel.textAlignment = .center
            actionLabel.isHidden = true
            reactionImageView.contentMode = .scaleAspectFit
            reactionImageView.isAccessibilityElement = false

            titleTextView.textContainer.maximumNumberOfLines = Self.titleLineLimit
            mainTextView.textContainer.maximumNumberOfLines = Self.descriptionLineLimit

            compactLabel.numberOfLines = 0
            compactLabel.lineBreakMode = .byWordWrapping
            compactLabel.lineBreakStrategy = []
            compactLabel.textAlignment = .left
            compactLabel.textColor = .systemBlackAndWhite
            compactLabel.isHidden = true

            avatarButton.addTarget(self, action: #selector(avatarButtonTapped), for: .touchUpInside)

            unreadTintView.backgroundColor = .systemPink

            let views: [UIView] = [
                actionLabel, reactionImageView,
                avatarView, avatarButton, titleTextView,
                mainTextView, footerTextView, compactLabel,
                unreadTintView,
            ]
            container.addSubviews(views)
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if let get = context?.snapshot, let snapshot = get as? Snapshot {
                actionLabel.frame = snapshot.actionViewRect
                reactionImageView.frame = snapshot.actionViewRect
                avatarView.frame = snapshot.avatarViewRect
                avatarButton.frame = avatarView.frame
                titleTextView.frame = snapshot.titleTextViewRect
                mainTextView.frame = snapshot.mainTextViewRect
                compactLabel.frame = snapshot.mainTextViewRect
                footerTextView.frame = snapshot.footerTextViewRect
                unreadTintView.frame = snapshot.unreadTintViewRect
            } else {
                assert(context?.snapshot == nil)
                actionLabel.frame = .zero
                reactionImageView.frame = .zero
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
            loadActionGlyph(nil)
            avatarView.loadImage(with: nil)
            titleTextView.attributedText = nil
            mainTextView.attributedText = nil
            footerTextView.attributedText = nil
            compactLabel.text = nil
            compactLabel.accessibilityLabel = nil
            compactLabel.isHidden = true
        }

        override func load(_ context: NotificationCell.Context) {
            super.load(context)

            unreadTintView.isHidden = context.read

            let snapshot = context.snapshot as? Snapshot
            loadActionGlyph(snapshot?.actionGlyph)
            if let snapshot {
                let compact = snapshot.compactLine
                compactLabel.isHidden = compact == nil
                titleTextView.isHidden = compact != nil
                mainTextView.isHidden = compact != nil
                footerTextView.isHidden = compact != nil
                if let compact {
                    compactLabel.font = compact.font
                    compactLabel.text = compact.text
                    compactLabel.accessibilityLabel = compact.text
                    avatarView.loadImage(with: nil)
                    avatarView.isHidden = true
                    avatarButton.isHidden = true
                    return
                }

                avatarView.loadImage(with: snapshot.avatarImage)
                titleTextView.attributedText = snapshot.titleText
                mainTextView.attributedText = snapshot.mainText
                footerTextView.attributedText = snapshot.footerText
                avatarView.isHidden = snapshot.avatarViewRect.isEmpty
                avatarButton.isHidden = avatarView.isHidden || context.notification?.actorId == nil
            }
        }

        private func loadActionGlyph(_ glyph: Snapshot.ActionGlyph?) {
            actionLabel.font = glyph?.font
            actionLabel.text = glyph?.emoji
            actionLabel.isHidden = glyph == nil
            actionLabel.isAccessibilityElement = glyph?.isSpoken == true

            reactionImageView.sd_cancelCurrentImageLoad()
            reactionImageView.image = nil
            customReactionURL = glyph?.customEmojiURL
            guard let url = customReactionURL else { return }

            // Leave the fallback visible until the custom emoji is available.
            reactionImageView.sd_setImage(
                with: url,
                placeholderImage: nil,
                options: [.retryFailed, .avoidAutoSetImage],
            ) { [weak self] image, _, _, _ in
                guard let self, customReactionURL == url, let image else { return }
                reactionImageView.image = image
                actionLabel.isHidden = true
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
        struct ActionGlyph: Hashable {
            let emoji: String
            let font: UIFont
            let customEmojiURL: URL?
            let isSpoken: Bool
        }

        struct CompactLine: Hashable {
            let text: String
            let font: UIFont
        }

        var id: UUID = .init()

        var renderHint: Any?

        var width: CGFloat = 0
        var height: CGFloat = 0

        var actionGlyph: ActionGlyph?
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
            hasher.combine(actionGlyph)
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
        let glyphSize: CGFloat = 24
        let avatarR = NotePreview.defaultAvatarSize + IH.preferredAvatarSizeOffset(usingWidth: width)
        let avatarSize = CGSize(width: avatarR, height: avatarR)
        let horizontalSpacing: CGFloat = 8
        let verticalSpacing: CGFloat = 8
        let unreadSize: CGFloat = 12
        let user = notification.actor(in: source)

        // Preserve client groups and actor-backed rows even when the actor isn't cached.
        let isCompact = hint.row.count == 1 && notification.actorId == nil && user == nil
        let traits = UITraitCollection(preferredContentSizeCategory: hint.contentSizeCategory)
        let fontMetrics = UIFontMetrics(forTextStyle: .body)
        // Scale the glyph within the fixed column without shifting the full row's content.
        let glyphFont = fontMetrics.scaledFont(for: .systemFont(ofSize: 18), maximumPointSize: 20, compatibleWith: traits)
        actionGlyph = makeActionGlyph(for: notification, source: source, font: glyphFont, isCompact: isCompact)
        actionViewRect = CGRect(x: padding, y: padding, width: glyphSize, height: glyphSize)
        let contentAlignment = actionViewRect.maxX + horizontalSpacing
        let contentWidth = width - padding - contentAlignment

        if isCompact {
            let text = hint.row.messageLines
                .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
                .filter { !$0.isEmpty }
                .joined(separator: " / ")
            let baseSize = CGFloat(AppConfig.current.defaultNoteFontSize) + IH.preferredFontSizeOffset(usingWidth: width)
            let font = fontMetrics.scaledFont(for: .systemFont(ofSize: baseSize), compatibleWith: traits)
            compactLine = CompactLine(text: text, font: font)
            // Measure with the label's wrapping settings at its final width, excluding the unread dot.
            let labelWidth = max(0, contentWidth - horizontalSpacing - unreadSize)
            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.lineBreakMode = .byWordWrapping
            paragraphStyle.lineBreakStrategy = []
            let textHeight = labelWidth > 0 ? (text as NSString).boundingRect(
                with: CGSize(width: labelWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font, .paragraphStyle: paragraphStyle],
                context: nil,
            ).height : 0
            mainTextViewRect = CGRect(
                x: contentAlignment,
                y: padding,
                width: labelWidth,
                height: max(glyphSize, ceil(max(textHeight, font.lineHeight))),
            )
            actionViewRect.origin.y = mainTextViewRect.midY - glyphSize / 2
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
            parser.options.contentSizeCategory = hint.contentSizeCategory
            parser.paragraphStyle.lineSpacing = IH.preferredParagraphStyleLineSpacing
            parser.paragraphStyle.paragraphSpacing = 2
            return parser
        }()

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
                y: padding,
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
            x: actionViewRect.midX - unreadSize / 2,
            y: actionViewRect.maxY + verticalSpacing,
            width: unreadSize,
            height: unreadSize,
        )

        let cellHeight = max(footerTextRect.maxY, actionViewRect.maxY) + padding

        self.width = width
        height = cellHeight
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

    private func makeActionGlyph(for notification: RemoteNotification, source: Source?, font: UIFont, isCompact: Bool) -> ActionGlyph {
        let fallback = notification.type.actionEmoji
        if notification.type == .reaction, let reaction = notification.reaction {
            if reaction.hasPrefix(":"), reaction.hasSuffix(":"), reaction.count > 2 {
                let name = String(reaction.dropFirst().dropLast())
                let url = source?.host.appendingPathComponent("emoji").appendingPathComponent(name).appendingPathExtension("webp")
                return ActionGlyph(emoji: fallback, font: font, customEmojiURL: url, isSpoken: false)
            }
            // Keep the complete Unicode grapheme, including modifiers, flags and keycaps.
            if reaction.count == 1, reaction.unicodeScalars.contains(where: {
                ($0.value > 0x7F && $0.properties.isEmoji) || $0.value == 0x20E3
            }) {
                return ActionGlyph(emoji: reaction, font: font, customEmojiURL: nil, isSpoken: !isCompact)
            }
        }
        return ActionGlyph(emoji: fallback, font: font, customEmojiURL: nil, isSpoken: false)
    }

    func invalidate() {
        width = 0
        height = 0
        actionGlyph = nil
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
