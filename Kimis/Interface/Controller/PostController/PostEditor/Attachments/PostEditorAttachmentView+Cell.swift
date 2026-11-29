//
//  PostEditorAttachmentView+Cell.swift
//  Kimis
//
//  Created by Lakr Aream on 2023/1/12.
//

import Combine
import Source
import UIKit

extension PostEditorAttachmentView {
    class AttachmentCell: UICollectionViewCell {
        static let cellId = "AttachmentCell"

        weak var source: Source? = Account.shared.source

        var attachment: Attachment? { didSet {
            if let attachment {
                preview.element = .init(with: attachment)
            } else {
                preview.element = nil
            }
        }}
        var indexPath: IndexPath?
        weak var representedPost: Post?
        let preview = NoteAttachmentView.Preview()
        let sensitiveBackground = UIView()
        let sensitiveIcon = UIImageView()

        let button = UIButton()

        override init(frame: CGRect) {
            super.init(frame: frame)

            preview.previewOption.disableSensitiveMask = true
            preview.previewOption.disableVideoPreview = true
            preview.isUserInteractionEnabled = false

            button.accessibilityLabel = NSLocalizedString("Attachment", comment: "Accessibility label for a draft attachment")
            button.showsMenuAsPrimaryAction = true
            button.isEnabled = false
            contentView.addSubview(button)

            button.addSubview(preview)

            contentView.addSubview(sensitiveBackground)
            sensitiveBackground.backgroundColor = .black
            sensitiveBackground.alpha = 0.5
            sensitiveBackground.snp.makeConstraints { make in
                make.edges.equalToSuperview()
            }
            sensitiveIcon.image = .init(systemName: "exclamationmark.triangle.fill")
            sensitiveIcon.tintColor = .white
            sensitiveIcon.contentMode = .scaleAspectFit
            contentView.addSubview(sensitiveIcon)
            sensitiveIcon.snp.makeConstraints { make in
                make.center.equalToSuperview()
                make.width.height.equalTo(24)
            }
            sensitiveBackground.isUserInteractionEnabled = false
            sensitiveIcon.isUserInteractionEnabled = false

            preview.clipsToBounds = true
            preview.layer.cornerRadius = IH.contentCornerRadius
            sensitiveBackground.clipsToBounds = true
            sensitiveBackground.layer.cornerRadius = IH.contentCornerRadius
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            preview.frame = contentView.bounds
            button.frame = contentView.bounds
        }

        override func prepareForReuse() {
            super.prepareForReuse()
            attachment = nil
            indexPath = nil
            representedPost = nil
            button.menu = nil
            button.isEnabled = false
            sensitiveBackground.isHidden = true
            sensitiveIcon.isHidden = true
        }

        func load(_ attachment: Attachment, atIndexPath indexPath: IndexPath, editOnPost post: Post) {
            self.attachment = attachment
            self.indexPath = indexPath
            representedPost = post
            button.menu = createMenu()
            button.isEnabled = button.menu != nil
            if attachment.isSensitive {
                sensitiveIcon.isHidden = false
                sensitiveBackground.isHidden = false
            } else {
                sensitiveIcon.isHidden = true
                sensitiveBackground.isHidden = true
            }
        }

        private func createMenu() -> UIMenu? {
            guard let attachment, let indexPath, let post = representedPost else { return nil }
            let attachmentID = attachment.attachId
            let isSensitive = attachment.isSensitive
            let sensitivityAction = UIAction(
                title: isSensitive
                    ? NSLocalizedString("Unmark as Sensitive", comment: "Menu action to remove sensitive content flag from an attachment")
                    : NSLocalizedString("Mark as Sensitive", comment: "Menu action to mark an attachment as sensitive content"),
                image: UIImage(systemName: isSensitive ? "eye" : "eye.slash"),
            ) { [weak self, weak post] _ in
                guard let self, let post, representedPost === post, self.attachment?.attachId == attachmentID else { return }
                updateAttachment(isSensitive: !isSensitive)
            }
            let deleteAction = UIAction(title: NSLocalizedString("Delete", comment: "Generic destructive delete action"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak post] _ in
                guard let post else { return }
                if post.attachments[safe: indexPath.row]?.attachId == attachmentID {
                    post.attachments.remove(at: indexPath.row)
                } else if let index = post.attachments.firstIndex(where: { $0.attachId == attachmentID }) {
                    post.attachments.remove(at: index)
                }
            }
            return UIMenu(children: [sensitivityAction, deleteAction])
        }

        func updateAttachment(isSensitive: Bool) {
            guard let source,
                  let post = representedPost,
                  let attachment
            else { return }
            let alert = UIAlertController(title: "⏳", message: NSLocalizedString("Updating attachment…", comment: "Progress alert message while updating an attachment"), preferredStyle: .alert)
            parentViewController?.present(alert, animated: true)
            DispatchQueue.global().async {
                defer { withMainActor {
                    alert.dismiss(animated: true)
                } }
                guard let result = source.req.requestDriveFileUpdate(
                    fileId: attachment.attachId,
                    isSensitive: isSensitive,
                ) else { return }
                post.attachments = post.attachments.map { attach in
                    if attach.attachId == result.attachId {
                        return result
                    }
                    return attach
                }
            }
        }

        func createContextMenuConfig() -> UIContextMenuConfiguration? {
            guard let menu = createMenu(), let attachment else {
                return nil
            }
            return .init(identifier: attachment.attachId as NSString) {
                nil
            } actionProvider: { _ in
                menu
            }
        }
    }
}
