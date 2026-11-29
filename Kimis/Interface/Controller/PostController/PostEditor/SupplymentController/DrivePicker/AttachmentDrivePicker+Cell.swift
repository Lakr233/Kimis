//
//  AttachmentDrivePicker+Cell.swift
//  Kimis
//
//  Created by Lakr Aream on 2023/1/9.
//

import SDWebImage
import Source
import UIKit

extension AttachmentDrivePicker {
    class AttachmentCell: UICollectionViewCell {
        static let cellId = "AttachmentCell"

        private var thumbnailURL: URL?
        private var originalURL: URL?
        private var isImage = false
        private var thumbnailLoad: SDWebImageCombinedOperation?
        private var ticket = UUID()
        private let thumbnailView = UIImageView()
        private let iconView = UIImageView()
        private let thumbnailIndicator = UIActivityIndicatorView(style: .medium)
        private let label = UILabel()

        let selectionHint: UIImageView = {
            let view = UIImageView()
            view.image = .init(systemName: "checkmark.circle.fill")
            view.tintColor = .accent
            view.contentMode = .scaleAspectFit
            return view
        }()

        let sensitiveHint: UIImageView = {
            let view = UIImageView()
            view.image = .init(systemName: "eye.slash")
            view.tintColor = .systemPink
            view.contentMode = .scaleAspectFit
            return view
        }()

        override init(frame: CGRect) {
            super.init(frame: frame)
            contentView.isUserInteractionEnabled = false
            contentView.layer.cornerRadius = IH.contentCornerRadius
            contentView.clipsToBounds = true
            contentView.backgroundColor = .systemBlackAndWhite.withAlphaComponent(0.05)

            thumbnailView.contentMode = .scaleAspectFill
            iconView.contentMode = .scaleAspectFit
            label.font = .systemFont(ofSize: 14, weight: .semibold)
            label.textAlignment = .center
            label.minimumScaleFactor = 0.5
            label.adjustsFontSizeToFitWidth = true
            label.textColor = .accent
            contentView.addSubviews([iconView, label, thumbnailIndicator, thumbnailView, sensitiveHint, selectionHint])
            isAccessibilityElement = true
            accessibilityTraits = .button
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let bounds = contentView.bounds
            thumbnailView.frame = bounds
            thumbnailIndicator.center = CGPoint(x: bounds.midX, y: bounds.midY)
            iconView.frame = CGRect(x: bounds.midX - 15, y: bounds.midY - 15, width: 30, height: 30)
            label.frame = CGRect(x: 8, y: iconView.frame.maxY, width: max(0, bounds.width - 16), height: max(0, bounds.midY - 15))

            let spacing: CGFloat = 4
            let hintSize: CGFloat = 32
            sensitiveHint.frame = CGRect(x: bounds.width - hintSize - spacing, y: bounds.height - hintSize - spacing, width: hintSize, height: hintSize)
            selectionHint.frame = CGRect(x: bounds.width - hintSize - spacing, y: spacing, width: hintSize, height: hintSize)
        }

        override func prepareForReuse() {
            super.prepareForReuse()
            isImage = false
            stopThumbnail()
            thumbnailURL = nil
            originalURL = nil
            accessibilityLabel = nil
            label.text = nil
            iconView.image = nil
            setSelection(false)
            sensitiveHint.isHidden = true
        }

        func configure(_ item: Source.NetworkWrapper.DriveFilePage.Item) {
            stopThumbnail()
            let attachment = item.attachment
            thumbnailURL = Thumbnail.remoteURL(item.thumbnailURL)
            originalURL = Thumbnail.originalURL(attachment)
            sensitiveHint.isHidden = !attachment.isSensitive
            let type = attachment.contentType.lowercased()
            isImage = type.hasPrefix("image/")
            accessibilityLabel = attachment.name
            label.text = isImage ? nil : attachment.name
            label.isHidden = isImage
            iconView.isHidden = isImage && (thumbnailURL != nil || originalURL != nil)
            let icon: String = if isImage { "photo" }
            else if type.hasPrefix("video/") { "play.rectangle" }
            else if type.hasPrefix("audio/") { "waveform" }
            else { "doc.text" }
            iconView.image = UIImage(systemName: icon)
        }

        func startThumbnail() {
            guard thumbnailLoad == nil, thumbnailView.image == nil,
                  let url = thumbnailURL ?? originalURL else { return }
            if isImage {
                iconView.isHidden = true
                thumbnailIndicator.startAnimating()
            }
            loadThumbnail(url, fallback: originalURL == url ? nil : originalURL, ticket: ticket)
        }

        private func loadThumbnail(_ url: URL, fallback: URL?, ticket: UUID) {
            thumbnailLoad = Thumbnail.load(url) { [weak self] image in
                // Defer even cache-hit callbacks until the operation has been assigned.
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.ticket == ticket else { return }
                    self.thumbnailLoad = nil
                    if let image {
                        self.thumbnailIndicator.stopAnimating()
                        self.thumbnailView.image = image
                        self.iconView.isHidden = true
                        self.label.isHidden = true
                    } else if let fallback {
                        self.loadThumbnail(fallback, fallback: nil, ticket: ticket)
                    } else {
                        self.thumbnailIndicator.stopAnimating()
                        self.iconView.isHidden = false
                    }
                }
            }
        }

        func stopThumbnail() {
            ticket = UUID()
            thumbnailLoad?.cancel()
            thumbnailLoad = nil
            thumbnailView.image = nil
            thumbnailIndicator.stopAnimating()
            iconView.isHidden = false
            label.isHidden = isImage
        }

        func setSelection(_ selected: Bool) {
            selectionHint.isHidden = !selected
            if selected {
                accessibilityTraits.insert(.selected)
            } else {
                accessibilityTraits.remove(.selected)
            }
        }
    }
}
