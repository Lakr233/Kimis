//
//  MKImageView.swift
//  main
//
//  Created by Lakr Aream on 2022/5/14.
//

import SDWebImage
import UIKit

class MKImageView: UIView, NoteRowImageConsumer {
    struct Request: Equatable, Hashable {
        let url: String?
        let blurHash: String?
        let sensitive: Bool
        let noteID: String?
        let attachmentID: String?

        init(url: String? = nil, blurHash: String? = nil, sensitive: Bool = false, noteID: String? = nil, attachmentID: String? = nil) {
            self.url = url
            self.blurHash = blurHash
            self.sensitive = sensitive
            self.noteID = noteID
            self.attachmentID = attachmentID
        }

        init(url: URL? = nil, blurHash: String? = nil, sensitive: Bool = false) {
            self.init(
                url: url?.absoluteString,
                blurHash: blurHash,
                sensitive: sensitive,
            )
        }
    }

    private var currentRequest: Request?
    private var requestedImage: Request?
    private var isNoteRowManaged = false

    override var isHidden: Bool {
        didSet { if isHidden != oldValue, isNoteRowManaged { noteRowImageVisibilityChanged() } }
    }

    struct Option: Equatable {
        var previewEnabled: Bool
        init(previewEnabled: Bool = false) {
            self.previewEnabled = previewEnabled
        }
    }

    var option: Option {
        didSet { updateOptionBehavior() }
    }

    let renderView: MKImageRenderView = .init()

    var isPreviewAllowed: Bool {
        !isHidden && currentRequest == requestedImage && renderView.isPreviewAllowed
    }

    init(option: Option = .init()) {
        self.option = option
        super.init(frame: .zero)
        clipsToBounds = true
        addSubview(renderView)

        updateOptionBehavior()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        renderView.frame = bounds
        updateRequestIfNeeded()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { isNoteRowManaged = noteRowPresenter != nil }
        if isNoteRowManaged { noteRowImageVisibilityChanged() }
    }

    func noteRowImageVisibilityChanged() {
        isNoteRowManaged = true
        if window != nil, allowsNoteRowImageLoad {
            setNeedsLayout()
        } else {
            renderView.cancelPendingLoad()
        }
    }

    func updateRequestIfNeeded() {
        assert(Thread.isMainThread)
        if currentRequest != requestedImage {
            currentRequest = requestedImage
            renderView.configure(with: requestedImage)
        }
        if !isNoteRowManaged || (window != nil && allowsNoteRowImageLoad) {
            renderView.startPendingLoad()
        } else {
            renderView.cancelPendingLoad()
        }
    }

    func clear() { loadImage(with: nil) }

    func loadImage(with request: Request?) {
        guard requestedImage != request else { return }
        requestedImage = request
        if isNoteRowManaged || noteRowPresenter != nil {
            // Invalidate the old binding now, even if this row will not lay out
            // again until it is displayed with different content.
            isNoteRowManaged = true
            currentRequest = nil
            renderView.configure(with: nil)
        }
        setNeedsLayout()
    }

    func updateOptionBehavior() {
        if option.previewEnabled {
            renderView.previewButton.accessibilityLabel = String(localized: "View Image")
            renderView.previewButton.addTarget(renderView, action: #selector(MKImageRenderView.preview), for: .touchUpInside)
        } else {
            renderView.previewButton.removeTarget(nil, action: nil, for: .allEvents)
        }
    }
}

class MKImageRenderView: UIView {
    let blurView = BlurHashView()
    let imageView: SDAnimatedImageView = {
        let view = SDAnimatedImageView()
        view.contentMode = .scaleAspectFill
        return view
    }()

    private var ticket: UUID = .init()
    private var pendingURL: URL?
    private var isLoading = false
    private var imageURL: URL?
    var onPreview: ((UIImage?) -> Void)?
    var isPreviewAllowed: Bool { imageURL != nil && sensitiveButton.isHidden }
    let previewButton: UIButton = TimelineAwareImagePreviewButton(frame: .zero)
    let sensitiveButton = SpoilerView()

    init() {
        super.init(frame: CGRect())
        clipsToBounds = true
        addSubviews([blurView, imageView, previewButton, sensitiveButton])
        sensitiveButton.onVisibilityChange = { [weak self] revealed in
            self?.previewButton.accessibilityElementsHidden = !revealed
        }
        sensitiveButton.hide()
        UIView.performWithoutAnimation { configure(with: nil) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = bounds
        for view in subviews {
            view.frame = bounds
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError()
    }

    func configure(with request: MKImageView.Request?) {
        assert(Thread.isMainThread)
        cancelPendingLoad()
        ticket = UUID()
        imageURL = request?.url.flatMap { URL(string: $0) }
        pendingURL = imageURL
        imageView.image = nil
        backgroundColor = .systemGray6
        blurView.setImage(withBlurHash: pendingURL == nil ? nil : request?.blurHash)
        if pendingURL != nil, request?.sensitive == true {
            sensitiveButton.show()
        } else {
            sensitiveButton.hide()
        }
    }

    func cancelPendingLoad() {
        guard isLoading else { return }
        isLoading = false
        ticket = UUID()
        // Cancel this view's subscription, not the shared downloader or cache.
        imageView.sd_cancelCurrentImageLoad()
    }

    func startPendingLoad() {
        assert(Thread.isMainThread)
        guard let url = pendingURL, !isLoading else { return }
        let ticket = UUID()
        self.ticket = ticket
        if let cache = SDImageCache.shared.imageFromMemoryCache(forKey: url.absoluteString) {
            pendingURL = nil
            imageView.image = cache
            blurView.setImage(withBlurHash: nil)
            return
        }

        isLoading = true
        imageView.sd_setImage(
            with: url,
            placeholderImage: nil,
            options: [.retryFailed, .continueInBackground, .avoidAutoSetImage],
            context: [.imageForceDecodePolicy: SDImageForceDecodePolicy.never.rawValue as NSNumber],
        ) { _, _, _ in } completed: { [weak self] image, _, _, _ in
            guard let self, self.ticket == ticket else { return }
            // The download is finished. Preserve its result across visibility
            // changes, but still guard the asynchronous decode against reuse.
            isLoading = false
            pendingURL = nil
            guard let image else { return }
            finalizeImageRequest(with: image, ticket: ticket)
        }
    }

    private func finalizeImageRequest(with image: UIImage, ticket: UUID) {
        DispatchQueue.global().async { [weak self] in
            let thumbnail = image.decodeForDisplay()
            withMainActor { [weak self] in
                guard let self, self.ticket == ticket, let thumbnail else { return }
                imageView.image = thumbnail
                blurView.setImage(withBlurHash: nil)
            }
        }
    }

    @objc func preview() {
        guard isPreviewAllowed, let url = imageURL, let controller = parentViewController else { return }
        if let onPreview {
            onPreview(imageView.image)
            return
        }
        let preview = ImagePreviewController(
            items: [.init(url: url)],
            initialImage: imageView.image,
            returnFocus: { [weak self] in
                guard let self, self.window != nil, self.imageURL == url, self.isPreviewAllowed else { return nil }
                return self.previewButton
            },
        )
        controller.present(preview, animated: true)
    }
}
