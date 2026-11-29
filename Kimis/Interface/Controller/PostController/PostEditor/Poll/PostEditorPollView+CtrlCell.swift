//
//  PostEditorPollView+CtrlCell.swift
//  Kimis
//
//  Created by Lakr Aream on 2023/1/13.
//

import Combine
import Source
import UIKit

extension PostEditorPollView {
    class PollEditorControlCell: TableViewCell, UITextViewDelegate {
        static let cellId = "PollEditorControlCell"

        var post: Post?
        var spacing: CGFloat = 0 {
            didSet {
                selectionTypeButton.snp.updateConstraints { make in
                    make.left.equalTo(addChoiceButton.snp.right).offset(spacing)
                }
                dateButton.snp.updateConstraints { make in
                    make.left.equalTo(selectionTypeButton.snp.right).offset(spacing)
                }
            }
        }

        let heightMeasureTextView = TextView.noneInteractive()
        let container = UIView()
        let addChoiceButton = UIButton()
        let selectionTypeButton = UIButton()
        let dateButton = UIButton()

        override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
            super.init(style: style, reuseIdentifier: reuseIdentifier)
            contentView.clipsToBounds = true

            contentView.addSubview(heightMeasureTextView)

            heightMeasureTextView.snp.makeConstraints { make in
                make.edges.equalToSuperview()
            }

            let textInset: CGFloat = 6
            heightMeasureTextView.layer.cornerRadius = IH.contentMiniItemCornerRadius
            heightMeasureTextView.backgroundColor = .accent.withAlphaComponent(0.1)
            heightMeasureTextView.textContainerInset = UIEdgeInsets(
                top: textInset,
                left: textInset,
                bottom: textInset,
                right: textInset,
            )
            heightMeasureTextView.isScrollEnabled = false
            heightMeasureTextView.font = .systemFont(ofSize: 16)
            heightMeasureTextView.text = "0xDEADBEEF"

            heightMeasureTextView.isHidden = true

            contentView.addSubview(container)
            container.snp.makeConstraints { make in
                make.edges.equalToSuperview()
            }

            let spacing: CGFloat = 4

            container.addSubview(addChoiceButton)
            addChoiceButton.snp.makeConstraints { make in
                make.width.equalTo(addChoiceButton.snp.height)
                make.left.equalToSuperview()
                make.top.bottom.equalToSuperview()
            }
            addChoiceButton.layer.cornerRadius = IH.contentMiniItemCornerRadius
            addChoiceButton.imageView?.contentMode = .scaleAspectFit
            addChoiceButton.imageView?.tintColor = .accent
            addChoiceButton.backgroundColor = .accent.withAlphaComponent(0.1)
            addChoiceButton.setImage(UIImage(systemName: "plus"), for: .normal)
            addChoiceButton.addTarget(self, action: #selector(addChoice), for: .touchUpInside)

            container.addSubview(selectionTypeButton)
            container.addSubview(dateButton)

            selectionTypeButton.snp.makeConstraints { make in
                make.left.equalTo(addChoiceButton.snp.right).offset(spacing)
                make.top.bottom.equalToSuperview()
                make.width.equalTo(selectionTypeButton.snp.height)
            }
            selectionTypeButton.layer.cornerRadius = IH.contentMiniItemCornerRadius
            selectionTypeButton.imageView?.contentMode = .scaleAspectFit
            selectionTypeButton.imageView?.tintColor = .accent
            selectionTypeButton.backgroundColor = .accent.withAlphaComponent(0.1)
            selectionTypeButton.accessibilityLabel = NSLocalizedString("Poll Type", comment: "Accessibility label for the poll type menu")
            selectionTypeButton.showsMenuAsPrimaryAction = true
            selectionTypeButton.isEnabled = false

            dateButton.snp.makeConstraints { make in
                make.left.equalTo(selectionTypeButton.snp.right).offset(spacing)
                make.top.bottom.equalToSuperview()
                make.right.equalToSuperview().offset(-40)
            }
            dateButton.layer.cornerRadius = IH.contentMiniItemCornerRadius
            dateButton.backgroundColor = .accent.withAlphaComponent(0.1)
            dateButton.titleLabel?.font = .systemFont(ofSize: 16)
            dateButton.titleEdgeInsets = .init(horizontal: 8, vertical: 0)
            dateButton.setTitleColor(.accent, for: .normal)
            dateButton.accessibilityLabel = NSLocalizedString("Poll Duration", comment: "Accessibility label for the poll duration menu")
            dateButton.showsMenuAsPrimaryAction = true
            dateButton.isEnabled = false
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func prepareForReuse() {
            super.prepareForReuse()
            post = nil
            selectionTypeButton.menu = nil
            selectionTypeButton.isEnabled = false
            selectionTypeButton.accessibilityValue = nil
            dateButton.menu = nil
            dateButton.isEnabled = false
            dateButton.accessibilityValue = nil
            cancellable.forEach { $0.cancel() }
            cancellable = []
        }

        func bind(post: Post) {
            self.post = post
            selectionTypeButton.menu = makeSelectionTypeMenu(for: post)
            selectionTypeButton.isEnabled = true
            dateButton.menu = makeDateMenu(for: post)
            dateButton.isEnabled = true

            post.updated
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    self?.updateButtonValues()
                }
                .store(in: &cancellable)
            updateButtonValues()
        }

        func updateButtonValues() {
            guard let post else { return }
            if post.poll?.multiple ?? false {
                selectionTypeButton.setImage(UIImage(systemName: "list.bullet"), for: .normal)
                selectionTypeButton.accessibilityValue = NSLocalizedString("Multiple Choice", comment: "Poll type allowing multiple selections")
            } else {
                selectionTypeButton.setImage(UIImage(systemName: "1.circle"), for: .normal)
                selectionTypeButton.accessibilityValue = NSLocalizedString("Single Choice", comment: "Poll type allowing a single selection")
            }
            let dateTitle: String
            if let date = post.poll?.expiresAt {
                let formatter = DateComponentsFormatter()
                formatter.unitsStyle = .abbreviated
                formatter.allowedUnits = [.day, .hour, .minute]
                dateTitle = formatter.string(from: date.timeIntervalSinceNow) ?? NSLocalizedString("Unknown", comment: "Fallback label when a value is unknown")
            } else {
                dateTitle = NSLocalizedString("No Expiration", comment: "Poll duration label when a poll never expires")
            }
            dateButton.setTitle(dateTitle, for: .normal)
            dateButton.accessibilityValue = dateTitle
        }

        @objc func addChoice() {
            HapticGenerator.make(.selectionChanged)
            if let post {
                if post.poll?.choices.count ?? 0 < 10 {
                    post.poll?.choices.append("")
                } else {
                    presentError(NSLocalizedString("Cannot add more choices", comment: "Error toast when reaching the maximum number of poll choices"))
                }
            }
        }

        private func makeSelectionTypeMenu(for post: Post) -> UIMenu {
            UIMenu(children: [
                UIAction(title: NSLocalizedString("Single Choice", comment: "Poll type allowing a single selection"), image: UIImage(systemName: "1.circle")) { [weak post] _ in
                    post?.poll?.multiple = false
                },
                UIAction(title: NSLocalizedString("Multiple Choice", comment: "Poll type allowing multiple selections"), image: UIImage(systemName: "list.bullet")) { [weak post] _ in
                    post?.poll?.multiple = true
                },
            ])
        }

        private func makeDateMenu(for post: Post) -> UIMenu {
            UIMenu(children: DateSelection.allCases.map { dateSelection in
                UIAction(title: dateSelection.describe) { [weak post] _ in
                    if dateSelection.rawValue <= 5 {
                        post?.poll?.expiresAt = nil
                    } else {
                        post?.poll?.expiresAt = Date().addingTimeInterval(dateSelection.rawValue + 1)
                    }
                }
            })
        }

        private enum DateSelection: Double, CaseIterable {
            case _5m = 300
            case _30m = 1800
            case _60m = 3600
            case _6h = 21600
            case _1d = 86400
            case _3d = 259_200
            case _7d = 604_800
            case _distantFuture = -1

            var describe: String {
                let interval = rawValue
                if interval <= 0 { return NSLocalizedString("No Expiration", comment: "Poll duration label when a poll never expires") }
                let formatter = DateComponentsFormatter()
                formatter.unitsStyle = .abbreviated
                formatter.allowedUnits = [.day, .hour, .minute]
                return formatter.string(from: TimeInterval(interval)) ?? NSLocalizedString("Unknown", comment: "Fallback label when a value is unknown")
            }
        }
    }
}
