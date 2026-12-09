//
//  PostEditorController.swift
//  Kimis
//
//  Created by Lakr Aream on 2023/1/6.
//

import Combine
import Source
import UIKit
import UniformTypeIdentifiers

private let stubContext = NoteCell.Context(kind: .main)

class PostEditorController: ViewController, UIGestureRecognizerDelegate, UIScrollViewDelegate, UIDropInteractionDelegate {
    var _title: String {
        if renoteId != nil { return NSLocalizedString("Renote", comment: "Navigation title when composing a renote or quote") }
        if replyId != nil { return NSLocalizedString("Reply", comment: "Navigation title when composing a reply") }
        return NSLocalizedString("New Note", comment: "Navigation title when composing a new note")
    }

    var renoteId: NoteID?
    var replyId: NoteID?
    let textParser: TextParser = {
        let parser = TextParser()
        parser.options.compactPreview = false
        parser.paragraphStyle.lineSpacing = IH.preferredParagraphStyleLineSpacing
        parser.paragraphStyle.paragraphSpacing = 0
        return parser
    }()

    let post: Post = .init()

    static let spacing = CGFloat(12)

    init() {
        toolbar = .init(post: post)
        editor = .init(post: post, spacing: Self.spacing, textParser: textParser)

        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private lazy var keyboard = KeyboardOcclusion(in: view)
    private weak var focusedEditor: UITextView?
    private var needsCaretReveal = false
    private var lastKeyboardFrame = CGRect.null
    private var lastViewport = CGRect.null
    private var floatingKeyboard = CGRect.null

    let container = UIScrollView()
    let userAvatar = AccountAvatarView()
    let avatarHint = UIImageView()
    let avatarHintBackground = UIView()
    let userTitle = TextView.noneInteractive()
    let editor: PostEditorView
    let renotePreview = NotePreviewSimple()
    let toolbar: PostEditorToolbarView

    override func viewDidLoad() {
        super.viewDidLoad()

        edgesForExtendedLayout = []

        let tapGesture = UITapGestureRecognizer(target: self, action: #selector(tappedAround))
        tapGesture.cancelsTouchesInView = false
        tapGesture.delegate = self
        view.addGestureRecognizer(tapGesture)

        let dropInteraction = UIDropInteraction(delegate: self)
        view.addInteraction(dropInteraction)

        navigationItem.leftBarButtonItems = [
            .init(
                title: NSLocalizedString("Cancel", comment: "Generic cancel button"),
                style: .plain,
                target: self,
                action: #selector(cancelButtonTapped),
            ),
        ]
        navigationItem.rightBarButtonItems = [
            .init(
                title: NSLocalizedString("Send", comment: "Navigation button to publish a note"),
                style: .done,
                target: self,
                action: #selector(sendButtonTapped),
            ),
        ]

        title = _title
        container.alwaysBounceVertical = true
        container.keyboardDismissMode = .interactive
        // The viewport is already inset around the bars and the keyboard.
        container.contentInsetAdjustmentBehavior = .never
        container.delegate = self
        editor.focusDidChange = { [weak self] textView, isEditing in
            guard let self else { return }
            if isEditing {
                focusedEditor = textView
            } else if focusedEditor === textView {
                focusedEditor = nil
            }
            requestCaretReveal()
        }
        editor.caretDidChange = { [weak self] textView in
            guard self?.focusedEditor === textView else { return }
            self?.requestCaretReveal()
        }
        view.addSubview(container)
        container.addSubviews([
            userAvatar,
            avatarHintBackground,
            avatarHint,
            userTitle,
            editor,
            renotePreview,
        ])

        userAvatar.isUserInteractionEnabled = false
        userTitle.isUserInteractionEnabled = false

        avatarHint.tintColor = .accent
        avatarHint.contentMode = .scaleAspectFit
        avatarHintBackground.backgroundColor = .white
        if replyId != nil {
            avatarHint.image = UIImage(systemName: "arrowshape.turn.up.left.circle.fill")
        } else if renoteId != nil {
            avatarHint.image = UIImage(systemName: "arrowshape.turn.up.right.circle.fill")
        } else {
            avatarHint.isHidden = true
            avatarHintBackground.isHidden = true
        }

        if renoteId != nil {
            editor.placeholderText = NSLocalizedString("Add a comment…", comment: "Composer placeholder when quoting/renoting a note")
        }
        if let replyId, let initialNote = source?.notes.retain(replyId) {
            defer { toolbar.updateIcons() }
            editor.placeholderText = NSLocalizedString("Write a reply…", comment: "Fallback composer placeholder when replying to a note")
            if let initialVis = Post.Visibility(rawValue: initialNote.visibility) {
                post.visibility = initialVis
            }
            if let user = source?.users.retain(initialNote.userId) {
                editor.placeholderText = String.localizedStringWithFormat(
                    NSLocalizedString("Reply to %@…", comment: "Composer placeholder when replying to a specific user; %@ is the user's display name"),
                    textParser.trimToPlainText(from: user.name),
                )
            }
            var replyingTo = [String]()
            var note: Note? = initialNote
            while let lookup = note, let user = source?.users.retain(lookup.userId) {
                note = nil
                replyingTo.append(user.absoluteUsername)
                if let nextReplyId = lookup.replyId {
                    note = source?.notes.retain(nextReplyId)
                }
            }
            replyingTo = replyingTo.filter {
                $0.lowercased() != source?.user.absoluteUsername.lowercased()
            }
            replyingTo.removeDuplicates()
            if !replyingTo.isEmpty {
                let quote = replyingTo.joined(separator: " ")
                post.text = quote + (replyingTo.count >= 3 ? "\n\n" : " ")
            }
        }

        post.updated
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateSendButtonAvailability()
            }
            .store(in: &cancellable)

        editor.$editorHeight
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.view.setNeedsLayout()
            }
            .store(in: &cancellable)

        source?.notesChange
            .filter { [weak self] val in
                val == self?.renoteId || val == self?.replyId
            }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.view.setNeedsLayout()
            }
            .store(in: &cancellable)

        view.addSubview(toolbar)

        updateSendButtonAvailability()

        _ = keyboard
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            viewIfLoaded?.setNeedsLayout()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateFrames()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        editor.activateFocus()
    }

    private var isSending = false

    override var keyCommands: [UIKeyCommand]? {
        let send = UIKeyCommand(input: "\r", modifierFlags: .command, action: #selector(sendFromKeyboard))
        send.wantsPriorityOverSystemBehavior = true
        let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(cancelFromKeyboard))
        escape.wantsPriorityOverSystemBehavior = true
        return [send, escape]
    }

    @objc private func sendFromKeyboard() {
        guard !isSending,
              focusedEditor?.markedTextRange == nil,
              isPostPossibleValidated()
        else { return }
        sendButtonTapped()
    }

    @objc private func cancelFromKeyboard() {
        guard !isSending, focusedEditor?.markedTextRange == nil else { return }
        cancelButtonTapped()
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var didHandleEvent = false
        for press in presses {
            guard let key = press.key else { continue }
            if key.keyCode == .keyboardEscape {
                cancelButtonTapped()
                didHandleEvent = true
            }
        }
        if didHandleEvent == false {
            super.pressesBegan(presses, with: event)
        }
    }

    func updateFrames() {
        let safeAreaInsets = view.safeAreaInsets
        let bounds = view.bounds.inset(by: UIEdgeInsets(top: 0, left: safeAreaInsets.left, bottom: 0, right: safeAreaInsets.right))
        if bounds.width <= 0 { return }

        textParser.options.fontSizeOffset = IH.preferredFontSizeOffset(usingWidth: bounds.width)
        textParser.options.contentSizeCategory = traitCollection.preferredContentSizeCategory
        let safeArea = view.safeAreaLayoutGuide.layoutFrame
        let keyboardFrame = keyboard.frame(in: safeArea)
        let dockedTop = keyboard.dockedTop(in: safeArea)
        // The body editor supplies its own input accessory. Poll choices do not,
        // so keep the composer toolbar above the keyboard while editing a choice.
        let showsAccessory = dockedTop != nil && focusedEditor?.inputAccessoryView != nil
        let toolbarHeight = PostEditorToolbarView.preferredHeight + (dockedTop == nil ? safeAreaInsets.bottom : 0)
        let toolbarBottom = dockedTop ?? bounds.maxY
        toolbar.frame = CGRect(x: bounds.minX, y: toolbarBottom - toolbarHeight, width: bounds.width, height: toolbarHeight)
        toolbar.isHidden = showsAccessory
        let top = max(bounds.minY, safeArea.minY)
        let bottom = showsAccessory ? toolbarBottom : toolbar.frame.minY
        container.frame = CGRect(x: bounds.minX, y: top, width: bounds.width, height: max(0, bottom - top))

        if let profile = Account.shared.source?.user {
            let user = User.converting(profile)
            userTitle.attributedText = textParser
                .compileUserHeader(with: user, lineBreak: false)
        }

        let padding = IH.preferredPadding(usingWidth: bounds.width)
        let spacing: CGFloat = Self.spacing
        var heightAnchor: CGFloat = 0

        let avatarSize = NoteView.defaultAvatarSize
            + IH.preferredAvatarSizeOffset(usingWidth: bounds.width)
        userAvatar.frame = CGRect(
            x: padding,
            y: heightAnchor + spacing,
            width: avatarSize,
            height: avatarSize,
        )
        heightAnchor = userAvatar.frame.maxY + spacing

        let tintIconSize: CGFloat = avatarSize / 3
        avatarHint.frame = CGRect(
            x: userAvatar.frame.maxX - tintIconSize,
            y: userAvatar.frame.maxY - tintIconSize,
            width: tintIconSize,
            height: tintIconSize,
        )
        avatarHintBackground.frame = avatarHint.frame.inset(by: UIEdgeInsets(inset: 4))
        avatarHintBackground.layer.cornerRadius = avatarHintBackground.frame.width / 2

        let contentAlign = userAvatar.frame.maxX + spacing
        let contentWidth = bounds.width - contentAlign - padding

        userTitle.frame = CGRect(
            x: contentAlign,
            y: userAvatar.frame.minY,
            width: contentWidth,
            height: userTitle.attributedText.measureHeight(usingWidth: contentWidth),
        )
        heightAnchor = userTitle.frame.maxY

        editor.frame = CGRect(
            x: contentAlign,
            y: heightAnchor + spacing,
            width: contentWidth,
            height: editor.editorHeight,
        )
        editor.updateViewFrame()
        editor.frame.size.height = editor.editorHeight
        heightAnchor = editor.frame.maxY + spacing

        if let renoteId {
            if renotePreview.snapshot == nil {
                renotePreview.snapshot = .init(
                    usingWidth: contentWidth,
                    target: renoteId,
                    context: stubContext, // weak var context will get this released
                    textParser: textParser,
                )
            }
            // notes may change
            renotePreview.snapshot?.render(usingWidth: contentWidth)
            renotePreview.updateNoteData()
            let height = renotePreview.snapshot?.height ?? 0
            assert(height > 0)
            renotePreview.frame = CGRect(
                x: contentAlign,
                y: heightAnchor,
                width: contentWidth,
                height: height,
            )
            heightAnchor = renotePreview.frame.maxY + spacing
        } else {
            renotePreview.isHidden = true
        }

        let size = CGSize(width: 0, height: heightAnchor + 50)
        if container.contentSize != size {
            container.contentSize = size
            needsCaretReveal = true
        }
        if lastViewport != container.frame || lastKeyboardFrame != keyboardFrame {
            needsCaretReveal = true
        }

        // Update the viewport immediately, but do not consume reveal work while
        // the user is scrolling or interactively dismissing the keyboard.
        guard needsCaretReveal, !container.isTracking, !container.isDragging,
              !container.isDecelerating else { return }
        needsCaretReveal = false
        lastViewport = container.frame
        lastKeyboardFrame = keyboardFrame
        floatingKeyboard = dockedTop == nil ? keyboardFrame : .null
        clearUnusedFloatingInset()
        revealFocusedCaret()
    }

    private func requestCaretReveal() {
        needsCaretReveal = true
        view.setNeedsLayout()
    }

    private func revealFocusedCaret() {
        guard let textView = focusedEditor, textView.isFirstResponder,
              textView.isDescendant(of: container), let selection = textView.selectedTextRange
        else { return }
        let caret = textView.convert(textView.caretRect(for: selection.end), to: view)
        guard !caret.isEmpty, caret.minY.isFinite, container.bounds.height > 0 else { return }

        let margin: CGFloat = 8
        let target = caret.insetBy(dx: -margin, dy: -margin)
        let viewport = container.frame
        let obstacle = floatingKeyboard.intersection(viewport)
        let originalOffset = container.contentOffset.y
        let minY = -container.adjustedContentInset.top
        var visible = viewport
        if !obstacle.isNull, target.minX < obstacle.maxX, target.maxX > obstacle.minX {
            let above = CGRect(x: viewport.minX, y: viewport.minY, width: viewport.width, height: obstacle.minY - viewport.minY)
            let below = CGRect(x: viewport.minX, y: obstacle.maxY, width: viewport.width, height: viewport.maxY - obstacle.maxY)
            let candidates = [above, below].filter {
                $0.height >= target.height && originalOffset + revealShift(target, in: $0) >= minY
            }
            if let nearest = candidates.min(by: { abs(revealShift(target, in: $0)) < abs(revealShift(target, in: $1)) }) {
                visible = nearest
            }
        }
        // A floating keyboard can cover the final row even at the natural scroll
        // limit. Add only the scroll range needed by the usable region above it.
        let extraBottom = viewport.maxY - visible.maxY
        if container.contentInset.bottom != extraBottom { container.contentInset.bottom = extraBottom }
        let shift = revealShift(target, in: visible)
        let maxY = max(minY, container.contentSize.height - container.bounds.height + container.adjustedContentInset.bottom)
        let offset = min(maxY, max(minY, originalOffset + shift))
        if abs(offset - container.contentOffset.y) > 0.5 {
            container.setContentOffset(CGPoint(x: container.contentOffset.x, y: offset), animated: false)
        }
    }

    private func revealShift(_ target: CGRect, in visible: CGRect) -> CGFloat {
        if target.maxY > visible.maxY { return target.maxY - visible.maxY }
        if target.minY < visible.minY { return target.minY - visible.minY }
        return 0
    }

    private func clearUnusedFloatingInset() {
        if container.contentInset.bottom != 0, floatingKeyboard.isNull || focusedEditor?.isFirstResponder != true {
            container.contentInset.bottom = 0
        }
    }

    func scrollViewDidEndDragging(_: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate, needsCaretReveal { view.setNeedsLayout() }
    }

    func scrollViewDidEndDecelerating(_: UIScrollView) {
        if needsCaretReveal { view.setNeedsLayout() }
    }

    func updateSendButtonAvailability() {
        let enabled = isPostPossibleValidated()
        navigationItem.rightBarButtonItems?.forEach {
            $0.isEnabled = enabled
        }
    }

    func isPostPossibleValidated() -> Bool {
        let textLimit = source?.instance.maxNoteTextLength ?? 0
        if post.text.count > textLimit { return false }
        if !post.hasContent, renoteId == nil { return false }
        if let poll = post.poll {
            if poll.choices.count < 2 { return false }
            if Set(poll.choices).count != poll.choices.count { return false }
            if poll.choices.contains("") { return false }
        }
        return true
    }

    // Only the background should toggle focus. Text selection, poll rows and
    // controls keep their own gestures, including the system editing menu.
    func gestureRecognizer(_: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var hit = touch.view
        while let item = hit, item !== container, item !== view {
            if item is UIControl || item is UITextView || item is UITableViewCell { return false }
            hit = item.superview
        }
        return true
    }

    @objc func tappedAround() {
        if focusedEditor?.isFirstResponder == true {
            view.endEditing(false)
        } else {
            editor.activateFocus()
        }
    }

    @objc func cancelButtonTapped() {
        if editor.post == .init() {
            dismiss(animated: true)
        } else {
            let alert = UIAlertController(
                title: NSLocalizedString("Discard Draft", comment: "Alert title confirming discarding an unsent note"),
                message: NSLocalizedString("Are you sure you want to discard this draft?", comment: "Alert message confirming discarding an unsent note"),
                preferredStyle: .alert,
            )
            alert.addAction(UIAlertAction(title: NSLocalizedString("Discard", comment: "Destructive button to discard a draft"), style: .destructive, handler: { [weak self] _ in
                self?.dismiss(animated: true)
            }))
            alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Generic cancel button"), style: .cancel))
            present(alert, animated: true)
        }
    }

    @objc func sendButtonTapped() {
        guard !isSending, let source, Account.shared.source === source else { return }
        isSending = true
        let post = post
        let renote = renoteId
        let reply = replyId

        let alert = UIAlertController(title: "✈️", message: NSLocalizedString("Sending note…", comment: "Progress alert message while sending a note"), preferredStyle: .alert)
        present(alert, animated: true)
        DispatchQueue.global().async {
            let result = source.req.requestNoteCreate(forPost: post, renote: renote, reply: reply) {
                Account.shared.source === source ? source.timeline : nil
            }
            withMainActor {
                alert.dismiss(animated: true) {
                    self.isSending = false
                    guard Account.shared.source === source else { return }
                    if let result {
                        for id in [result.noteId, reply, renote].compactMap({ $0 }) {
                            NotificationCenter.default.post(name: .postSent, object: id)
                        }
                        self.dismiss(animated: true)
                    } else {
                        let alert = UIAlertController(
                            title: NSLocalizedString("Error", comment: "Generic error alert title"),
                            message: NSLocalizedString("Unable to send note. Try again later.", comment: "Error alert message when publishing a note fails"),
                            preferredStyle: .alert,
                        )
                        alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: "Alert acknowledgement button"), style: .cancel))
                        self.present(alert, animated: true)
                    }
                }
            }
        }
    }

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        print("[*] PostEditorController drop delegate", interaction, session, "\n", session.items.map(\.itemProvider))
        var canHandleDrop = true
        for provider in session.items.map(\.itemProvider) {
            if session.localDragSession != nil {
                canHandleDrop = false
            }
            if canHandleDrop, provider.hasItemConformingToTypeIdentifier(UTType.folder.identifier) {
                canHandleDrop = false
            }
            if canHandleDrop, !provider.hasItemConformingToTypeIdentifier(UTType.item.identifier) {
                canHandleDrop = false
            }
        }
        print("[*] PostEditorController drop delegate reply \(session) canHandleDrop? \(canHandleDrop)")
        return canHandleDrop
    }

    func dropInteraction(_: UIDropInteraction, sessionDidUpdate _: UIDropSession) -> UIDropProposal {
        .init(operation: .copy)
    }

    func dropInteraction(_: UIDropInteraction, sessionDidEnter _: UIDropSession) {
        withUIKitAnimation {
            self.view.backgroundColor = .accent.withAlphaComponent(0.1)
        }
    }

    func dropInteraction(_: UIDropInteraction, sessionDidEnd _: UIDropSession) {
        withUIKitAnimation {
            self.view.backgroundColor = .platformBackground
        }
    }

    func dropInteraction(_: UIDropInteraction, performDrop session: UIDropSession) {
        let items = session.items
        let group = DispatchGroup()
        var urls = [URL]()
        let lock = NSLock()
        let copyToTempDir = temporaryDirectory
            .appendingPathExtension("Drop")
        try? FileManager.default.createDirectory(at: copyToTempDir, withIntermediateDirectories: true)
        for provider in items.map(\.itemProvider) {
            group.enter()
            provider.loadFileRepresentation(
                forTypeIdentifier: UTType.item.identifier,
            ) { url, _ in
                lock.lock()
                defer { lock.unlock() }
                defer { group.leave() }
                guard let url else { return }
                let rand = copyToTempDir
                    .appendingPathComponent(UUID().uuidString)
                try? FileManager.default.createDirectory(at: rand, withIntermediateDirectories: true)
                let newUrl = rand.appendingPathComponent(url.lastPathComponent)
                try? FileManager.default.removeItem(at: newUrl)
                try? FileManager.default.copyItem(at: url, to: newUrl)
                guard FileManager.default.fileExists(atPath: newUrl.path) else { return }
                urls.append(newUrl)
            }
        }

        DispatchQueue.global().async {
            group.wait()
            guard !urls.isEmpty else {
                presentError(NSLocalizedString("Unable to load file", comment: "Error toast when dropped files cannot be loaded"))
                return
            }
            print("[*] drop files\n", urls.map(\.path).joined(separator: "\n"))
            withMainActor {
                self.toolbar.resolveFilesAndUpload(at: urls)
            }
        }
    }
}
