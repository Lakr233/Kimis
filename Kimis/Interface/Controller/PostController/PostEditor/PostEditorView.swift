//
//  PostEditorView.swift
//  Kimis
//
//  Created by Lakr Aream on 2023/1/2.
//

import Combine
import Source
import UIKit

private var kDefaultPlaceholderText: String {
    NSLocalizedString("How's it going?", comment: "Default placeholder text in the note composer")
}

class PostEditorView: UIView, UITextViewDelegate {
    weak var source: Source? = Account.shared.source
    var cancellable: Set<AnyCancellable> = []

    @Published var editorHeight: CGFloat = 100

    let post: Post

    private let textParser: TextParser

    private let spacing: CGFloat
    private let placeholder = TextView.noneInteractive()
    private let visibilityButton = UIButton()
    private let mainTextEditor = TextView(editable: true, selectable: true, disableLink: true)
    private let pollEditor: PostEditorPollView
    private let attachmentsEditor: PostEditorAttachmentView

    let toolbar: PostEditorToolbarView
    var focusDidChange: ((UITextView, Bool) -> Void)?
    var caretDidChange: ((UITextView) -> Void)?

    var placeholderText: String {
        get { placeholder.text ?? "" }
        set { placeholder.text = newValue }
    }

    init(
        post: Post,
        spacing: CGFloat,
        textParser: TextParser,
    ) {
        self.post = post
        self.textParser = textParser
        self.spacing = spacing
        toolbar = .init(post: post)
        pollEditor = .init(post: post, spacing: spacing / 2)
        attachmentsEditor = .init(post: post, spacing: spacing / 2)

        super.init(frame: .zero)

        clipsToBounds = false
        addSubviews([
            mainTextEditor,
            placeholder,
            pollEditor,
            attachmentsEditor,
        ])
        placeholder.textContainer.maximumNumberOfLines = 1
        placeholder.isUserInteractionEnabled = false
        placeholderText = kDefaultPlaceholderText
        placeholder.font = textParser.getFont()
        placeholder.textColor = textParser.color.secondary
        mainTextEditor.text = ""
        mainTextEditor.delegate = self
        mainTextEditor.font = textParser.getFont()

        mainTextEditor.inputAccessoryView = toolbar
        pollEditor.focusDidChange = { [weak self] in self?.focusDidChange?($0, $1) }
        pollEditor.caretDidChange = { [weak self] in self?.caretDidChange?($0) }

        post.updated
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.postDidUpdate()
            }
            .store(in: &cancellable)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateViewFrame()
    }

    func postDidUpdate() {
        resyncValues()
        updateEditorHints()
        pollEditor.reloadAndPrepareForNewFrame()
        attachmentsEditor.reloadAndPrepareForNewFrame()
        updateViewFrame()
    }

    func resyncValues() {
        if mainTextEditor.markedTextRange == nil, mainTextEditor.text != post.text {
            mainTextEditor.executeFocusedUpdate { mainTextEditor in
                mainTextEditor.text = post.text
            }
        }
    }

    func updateViewFrame() {
        var heightAnchor: CGFloat = 0
        let width = bounds.width

        guard width > 0, width.isFinite else { return }
        let font = textParser.getFont()
        if placeholder.font != font { placeholder.font = font }
        if mainTextEditor.markedTextRange == nil, mainTextEditor.font != font {
            mainTextEditor.executeFocusedUpdate { $0.font = font }
            caretDidChange?(mainTextEditor)
        }
        let placeholderLines = textParser.options.contentSizeCategory?.isAccessibilityCategory == true ? 0 : 1
        placeholder.textContainer.maximumNumberOfLines = placeholderLines
        let holderHeight = placeholder.attributedText.measureHeight(usingWidth: width, lineLimit: placeholderLines)
        let isEmpty = mainTextEditor.attributedText.length == 0
        // Size the live TextKit editor so intentional blank lines and the caret's
        // trailing line count too. Detached display-text measurement trims them.
        let fitting = mainTextEditor.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let textHeight = max(ceil(font.lineHeight), ceil(fitting), isEmpty ? holderHeight : 0)
        mainTextEditor.frame = CGRect(
            x: 0, y: heightAnchor,
            width: width, height: textHeight,
        )
        placeholder.frame = CGRect(
            x: 0,
            y: heightAnchor + textHeight - holderHeight,
            width: width,
            height: holderHeight,
        )
        placeholder.isHidden = !isEmpty
        heightAnchor = mainTextEditor.frame.maxY

        pollEditor.frame = CGRect(
            x: 0,
            y: heightAnchor + spacing,
            width: width,
            height: pollEditor.contentSize.height,
        )
        if pollEditor.contentSize.height <= 0 {
            pollEditor.isHidden = true
        } else {
            pollEditor.isHidden = false
            heightAnchor = pollEditor.frame.maxY
        }

        attachmentsEditor.frame = CGRect(
            x: 0,
            y: heightAnchor + spacing,
            width: width,
            height: attachmentsEditor.contentSize.height,
        )
        if attachmentsEditor.contentSize.height <= 0 {
            attachmentsEditor.isHidden = true
        } else {
            attachmentsEditor.isHidden = false
            heightAnchor = attachmentsEditor.frame.maxY
        }

        if editorHeight != heightAnchor { editorHeight = heightAnchor }
    }

    func activateFocus() {
        mainTextEditor.becomeFirstResponder()
    }

    func textViewDidChange(_ textView: UITextView) {
        if textView == mainTextEditor { post.text = textView.text }
        caretDidChange?(textView)
    }

    func textView(_: UITextView, shouldInteractWith _: URL, in _: NSRange, interaction _: UITextItemInteraction) -> Bool {
        false
    }

    func textView(_: UITextView, shouldInteractWith _: NSTextAttachment, in _: NSRange, interaction _: UITextItemInteraction) -> Bool {
        false
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        post.selectionHint = textView.selectedRange
        caretDidChange?(textView)
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        focusDidChange?(textView, true)
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        cleanTextAttribute()
        focusDidChange?(textView, false)
    }

    func cleanTextAttribute() {
        let text = mainTextEditor.text
        mainTextEditor.attributedText = nil
        mainTextEditor.text = text
        mainTextEditor.font = textParser.getFont()
    }

    func updateEditorHints() {
        guard mainTextEditor.markedTextRange == nil else { return }
        mainTextEditor.executeFocusedUpdate { textView in
            textView.font = textParser.getFont()

            if let text = textView.attributedText.mutableCopy() as? NSMutableAttributedString {
                if let limit = source?.instance.maxNoteTextLength,
                   limit < text.length
                {
                    text.addAttributes([
                        .backgroundColor: UIColor.systemRed.withAlphaComponent(0.25),
                    ], range: NSRange(location: limit, length: text.length - limit))
                    textView.attributedText = text
                } else {
                    text.removeAttribute(.backgroundColor, range: NSRange(location: 0, length: text.length))
                    textView.attributedText = text
                }
            }
        }
    }
}
