//
//  ToolbarView.swift
//  Kimis
//
//  Created by Lakr Aream on 2023/1/6.
//

import Combine
import Litext
import Source
import UIKit

extension PostEditorToolbarView {
    func createToolButtons() -> [ToolItemButton] {
        [
            createButtonsForVisibility(),

            createButtonsForPictureAttachment(),
            createButtonsForFileAttachments(),
            createButtonsForCloudDrive(),

            createButtonsForPoll(),

            createButtonsForEmoji(),
            createButtonsForUser(),
        ].flatMap(\.self)
    }
}

class PostEditorToolbarView: UIView {
    weak var source: Source? = Account.shared.source
    var cancellable: Set<AnyCancellable> = []

    let post: Post
    let sep = UIView()
    let stackView = UIStackView()
    let scrollView = UIScrollView()
    let textLengthLimitLabel = PostEditorCounterLabel(alignment: .right)

    var toolButtons: [ToolItemButton] = []

    init(post: Post) {
        self.post = post
        super.init(frame: .zero)
        toolButtons = createToolButtons()

        backgroundColor = .platformBackground

        frame.size.height = Self.preferredHeight

        addSubview(sep)
        sep.backgroundColor = .separator
        sep.snp.makeConstraints { make in
            make.left.right.top.equalToSuperview()
            make.height.equalTo(0.5)
        }

        addSubview(textLengthLimitLabel)
        textLengthLimitLabel.snp.makeConstraints { make in
            make.right.equalToSuperview().offset(-Self.spacing)
            make.top.equalToSuperview().offset(Self.spacing)
            make.width.equalTo(100)
            make.height.equalTo(Self.toolItemSize)
        }

        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceVertical = false
        scrollView.alwaysBounceHorizontal = true
        scrollView.clipsToBounds = false
        addSubview(scrollView)
        scrollView.snp.makeConstraints { make in
            make.left.equalToSuperview().offset(Self.spacing)
            make.right.equalTo(textLengthLimitLabel.snp.left).offset(-Self.spacing)
            make.top.equalToSuperview().offset(Self.spacing)
            make.height.equalTo(Self.toolItemSize)
        }

        stackView.axis = .horizontal
        stackView.distribution = .equalSpacing
        stackView.spacing = Self.spacing
        stackView.alignment = .center
        stackView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stackView)
        stackView.snp.makeConstraints { make in
            make.left.equalToSuperview()
            make.top.bottom.equalToSuperview()
        }

        for button in toolButtons {
            button.snp.makeConstraints { make in
                make.width.height.equalTo(Self.toolItemSize)
            }
            stackView.addArrangedSubview(button)
        }

        post.updated
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateIcons()
                self?.updateTextLimit()
            }
            .store(in: &cancellable)
        updateTextLimit()

        setNeedsLayout()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutIfNeeded()
        scrollView.contentSize = CGSize(
            width: stackView.frame.width,
            height: 0,
        )
    }

    func updateIcons() {
        for toolItem in toolButtons {
            toolItem.updateAppearance()
        }
    }

    private func updateTextLimit() {
        let textLeft = (source?.instance.maxNoteTextLength ?? 0) - post.text.count
        let color: UIColor = if textLeft <= 0 {
            .systemRed
        } else if textLeft <= 10 {
            .systemOrange
        } else {
            .accent
        }
        textLengthLimitLabel.setText("\(textLeft)", color: color)
    }

    func resolveFilesAndUpload(at files: [URL]) {
        print("[*] preparing \(files.count) item(s) for upload")
        withMainActor {
            let controller = AttachUploadController(post: self.post, files: files)
            self.insertViewController(controller)
        }
    }

    func insertViewController(_ controller: UIViewController) {
        guard let nav = parentViewController?.navigationController else {
            assertionFailure()
            return
        }
        nav.pushViewController(controller, animated: true)
    }
}

/// A static, single-line counter for the toolbar and attachment upload rows.
final class PostEditorCounterLabel: UIView {
    private let label = TextLabelView(frame: .zero)
    private let font = UIFont.monospacedSystemFont(ofSize: 14, weight: .regular)
    private let paragraphStyle = NSMutableParagraphStyle()
    private var text = ""
    private var color = UIColor.accent

    init(alignment: NSTextAlignment) {
        super.init(frame: .zero)
        paragraphStyle.alignment = alignment
        isUserInteractionEnabled = false
        accessibilityTraits = .staticText
        label.isAccessibilityElement = false
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError()
    }

    func setText(_ text: String, color: UIColor = .accent) {
        guard self.text != text || self.color != color else { return }
        self.text = text
        self.color = color
        accessibilityLabel = text.isEmpty ? nil : text
        isAccessibilityElement = !text.isEmpty
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Litext lays out from the top. Center a one-line drawing area in the fixed counter slot.
        let height = font.lineHeight.rounded(.up)
        label.frame = CGRect(x: 0, y: (bounds.height - height) / 2, width: bounds.width, height: height)
        label.attributedText = NSAttributedString(string: textFitting(width: bounds.width), attributes: [
            .font: font,
            .foregroundColor: color.resolvedColor(with: traitCollection),
            .paragraphStyle: paragraphStyle,
        ])
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            setNeedsLayout()
        }
    }

    private func textFitting(width: CGFloat) -> String {
        func fits(_ string: String) -> Bool {
            (string as NSString).size(withAttributes: [.font: font]).width <= width
        }

        guard !fits(text) else { return text }
        // Truncate before handing the text to Litext so it cannot wrap. VoiceOver gets the full value.
        let ellipsis = "…"
        guard fits(ellipsis) else { return "" }
        var prefix = text[...]
        while !prefix.isEmpty {
            prefix.removeLast()
            let candidate = String(prefix) + ellipsis
            if fits(candidate) { return candidate }
        }
        return ellipsis
    }
}
