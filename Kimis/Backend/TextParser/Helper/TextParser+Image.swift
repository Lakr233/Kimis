//
//  TextParser+Image.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/10.
//

import Foundation
import SDWebImage
import SubviewAttachingTextView
import UIKit

private let placeholder = UIImage(
    color: .gray.withAlphaComponent(0.5),
    size: .init(width: 50, height: 50),
)
.withRoundedCorners(radius: 8)

extension TextParser {
    class ImageAttachment: SubviewTextAttachment {
        private let provider: TextAttachedViewProvider

        init(image: UIImage, size: CGSize, tintColor: UIColor) {
            provider = ImageAttachmentProvider(image: image, size: size, tintColor: tintColor)
            super.init(viewProvider: provider)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }

    private class ImageAttachmentProvider: TextAttachedViewProvider {
        let target: UIImage
        let tintColor: UIColor
        let size: CGSize

        init(image: UIImage, size: CGSize, tintColor: UIColor) {
            target = image
            self.size = size
            self.tintColor = tintColor
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func instantiateView(for _: SubviewTextAttachment, in _: SubviewAttachingTextViewBehavior) -> UIView {
            let view = UIImageView(image: target)
            view.contentMode = .scaleAspectFit
            view.layer.minificationFilter = .trilinear
            return view
        }

        func bounds(for _: SubviewTextAttachment, textContainer _: NSTextContainer?, proposedLineFragment _: CGRect, glyphPosition _: CGPoint) -> CGRect {
            CGRect(x: 0, y: -2, width: size.width, height: size.height)
        }
    }

    class RemoteImageAttachment: SubviewTextAttachment {
        let provider: TextAttachedViewProvider
        init(url: URL, size: CGSize, cornerRadius: CGFloat = 0) {
            provider = RemoteImageAttachmentProvider(url: url, size: size, cornerRadius: cornerRadius)
            super.init(viewProvider: provider)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }

    private class RemoteImageAttachmentProvider: TextAttachedViewProvider {
        let url: URL
        let size: CGSize
        let cornerRadius: CGFloat

        init(url: URL, size: CGSize, cornerRadius: CGFloat = 0) {
            self.url = url
            self.size = size
            self.cornerRadius = cornerRadius
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func instantiateView(for _: SubviewTextAttachment, in _: SubviewAttachingTextViewBehavior) -> UIView {
            let view = NoteRemoteImageView(url: url, placeholder: placeholder)
            view.contentMode = .scaleAspectFit
            view.layer.minificationFilter = .trilinear
            view.clipsToBounds = true
            view.layer.cornerRadius = cornerRadius
            return view
        }

        func bounds(for _: SubviewTextAttachment, textContainer _: NSTextContainer?, proposedLineFragment _: CGRect, glyphPosition _: CGPoint) -> CGRect {
            .init(x: 0, y: -2, width: size.width, height: size.height)
        }
    }
}

/// A single consumer of the shared emoji/image loader. A visibility pause
/// preserves both the placeholder and any finished image.
final class NoteRemoteImageView: UIImageView, NoteRowImageConsumer {
    private let url: URL
    private var ticket: UUID?
    private var settled = false

    init(url: URL, placeholder: UIImage? = nil) {
        self.url = url
        super.init(frame: .zero)
        image = placeholder
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        noteRowImageVisibilityChanged()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        noteRowImageVisibilityChanged()
    }

    func noteRowImageVisibilityChanged() {
        guard window != nil, allowsNoteRowImageLoad else {
            if ticket != nil {
                ticket = nil
                sd_cancelCurrentImageLoad()
            }
            return
        }
        guard ticket == nil, !settled else { return }
        let ticket = UUID()
        self.ticket = ticket
        sd_setImage(with: url, placeholderImage: image, options: [.avoidAutoSetImage], completed: { [weak self] image, _, _, _ in
            guard let self, self.ticket == ticket else { return }
            self.ticket = nil
            settled = true
            if let image { self.image = image }
        })
    }
}

// MarkdownView renders image markup as links. Keep body images in the same
// TextKit layout as the existing MFM text, emoji, and links instead.
final class NoteInlineImageAttachment: SubviewTextAttachment {
    init(url: URL, alt: String, width: CGFloat, requiresReveal: Bool) {
        super.init(viewProvider: NoteInlineImageProvider(
            url: url,
            alt: alt,
            width: width,
            requiresReveal: requiresReveal,
        ))
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private final class NoteInlineImageProvider: TextAttachedViewProvider {
    let url: URL
    let alt: String
    let size: CGSize
    let requiresReveal: Bool

    init(url: URL, alt: String, width: CGFloat, requiresReveal: Bool) {
        self.url = url
        self.alt = alt
        size = CGSize(width: width, height: width * 9 / 16)
        self.requiresReveal = requiresReveal
    }

    func instantiateView(for _: SubviewTextAttachment, in _: SubviewAttachingTextViewBehavior) -> UIView {
        NoteInlineImageView(provider: self)
    }

    func bounds(for _: SubviewTextAttachment, textContainer _: NSTextContainer?, proposedLineFragment _: CGRect, glyphPosition _: CGPoint) -> CGRect {
        CGRect(origin: .zero, size: size)
    }
}

final class NoteBodyTextView: TextView, NoteRowImageConsumer {
    private var laidOutImages: [NoteInlineImageView] = []
    private var viewportObservations: [NSKeyValueObservation] = []

    override var attributedText: NSAttributedString! {
        get { super.attributedText }
        set {
            laidOutImages.forEach { $0.cancelLoad() }
            laidOutImages.removeAll()
            viewportObservations.removeAll()
            super.attributedText = newValue
            setNeedsLayout()
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        viewportObservations.removeAll()
        if window != nil { setNeedsLayout() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let images = subviews.compactMap { $0 as? NoteInlineImageView }
        let previousImages = laidOutImages
        laidOutImages.removeAll(keepingCapacity: true)
        guard !images.isEmpty else {
            viewportObservations.removeAll()
            return
        }

        // The attachment library creates views even for glyphs omitted by the timeline line limit.
        let visibleGlyphs = layoutManager.glyphRange(for: textContainer)
        let byProvider = images.reduce(into: [ObjectIdentifier: NoteInlineImageView]()) { views, image in
            views[ObjectIdentifier(image.provider)] = image
        }
        textStorage.enumerateAttribute(.attachment, in: textStorage.full) { attachment, range, _ in
            guard let attachment = attachment as? NoteInlineImageAttachment,
                  let image = byProvider[ObjectIdentifier(attachment.viewProvider)]
            else { return }
            let glyph = layoutManager.glyphIndexForCharacter(at: range.location)
            let visible = NSLocationInRange(glyph, visibleGlyphs)
                && !NSLocationInRange(glyph, layoutManager.truncatedGlyphRange(inLineFragmentForGlyphAt: glyph))
                && !image.isHidden && bounds.intersects(image.frame)
            image.alpha = visible ? 1 : 0
            if visible { laidOutImages.append(image) }
        }
        previousImages.filter { previous in !laidOutImages.contains { $0 === previous } }.forEach { $0.cancelLoad() }
        loadImagesInViewport()
    }

    func noteRowImageVisibilityChanged() {
        loadImagesInViewport()
    }

    fileprivate func loadImagesInViewport() {
        let candidates = laidOutImages.filter { $0.superview === self && $0.needsImage }
        guard let window, allowsNoteRowImageLoad, !candidates.isEmpty else {
            candidates.forEach { $0.cancelLoad() }
            viewportObservations.removeAll()
            return
        }

        var viewport = window.bounds
        var ancestor: UIView? = self
        var scrollViews: [UIScrollView] = []
        while let view = ancestor, view !== window {
            if view.isHidden || view.alpha <= 0.01 {
                candidates.forEach { $0.cancelLoad() }
                viewportObservations.removeAll()
                return
            }
            if view.clipsToBounds || view is UIScrollView {
                viewport = viewport.intersection(view.convert(view.bounds, to: window))
            }
            if let scrollView = view as? UIScrollView, scrollView !== self {
                scrollViews.append(scrollView)
            }
            ancestor = view.superview
        }

        for image in candidates {
            if viewport.intersects(image.convert(image.bounds, to: window)) {
                image.loadIfAllowed()
            } else {
                image.cancelLoad()
            }
        }

        // Keep watching both waiting and in-flight images so a body image
        // leaving the viewport can release its own operation immediately.
        if viewportObservations.isEmpty, candidates.contains(where: \.needsImage) {
            viewportObservations = scrollViews.map { scrollView in
                scrollView.observe(\.contentOffset) { [weak self] _, _ in
                    self?.loadImagesInViewport()
                }
            }
        }
    }

    fileprivate func imageLoadDidSettle() {
        if !laidOutImages.contains(where: \.needsImage) { viewportObservations.removeAll() }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        // Nonselectable TextViews otherwise only hit-test MFM links.
        if bounds.contains(point), subviews.contains(where: {
            guard let image = $0 as? NoteInlineImageView else { return false }
            return !image.isHidden && image.alpha > 0 && image.canInteract && image.frame.contains(point)
        }) {
            return true
        }
        return super.point(inside: point, with: event)
    }
}

private final class NoteInlineImageView: UIView {
    let provider: NoteInlineImageProvider
    private let imageView = UIImageView()
    private let label = UILabel()
    private let button = UIButton(type: .system)
    private var revealed: Bool
    private var requestID: UUID?
    private var operation: (any SDWebImageOperation)?
    private var imageData: Data?
    private var failed = false

    var canInteract: Bool { !button.isHidden }
    var needsImage: Bool { revealed && !isHidden && imageView.image == nil && !failed }

    init(provider: NoteInlineImageProvider) {
        self.provider = provider
        revealed = !provider.requiresReveal
        super.init(frame: .zero)
        clipsToBounds = true
        layer.cornerRadius = 8
        backgroundColor = .secondarySystemBackground
        imageView.contentMode = .scaleAspectFit
        label.textColor = .secondaryLabel
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textAlignment = .center
        label.numberOfLines = 3
        button.addTarget(self, action: #selector(tapped), for: .touchUpInside)
        addSubviews([imageView, label, button])
        updatePresentation()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        imageView.frame = bounds
        button.frame = bounds
        label.frame = bounds.insetBy(dx: 8, dy: 4)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { cancelLoad() }
    }

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        if superview == nil { cancelLoad() }
    }

    func loadIfAllowed() {
        guard window != nil, needsImage, requestID == nil else { return }
        let id = UUID()
        requestID = id
        let pending = SDWebImageManager.shared.loadImage(
            with: provider.url,
            options: [.scaleDownLargeImages],
            context: [
                .imageLoader: Self.downloader,
                .cacheKeyFilter: Self.cacheKeyFilter,
                .downloadRequestModifier: Self.requestModifier,
            ],
            progress: nil,
        ) { [weak self] image, data, _, _, finished, _ in
            guard let self, finished, requestID == id else { return }
            requestID = nil
            operation = nil
            imageData = data
            imageView.image = image
            failed = image == nil
            updatePresentation()
            (superview as? NoteBodyTextView)?.imageLoadDidSettle()
        }
        if requestID == id { operation = pending }
    }

    func cancelLoad() {
        requestID = nil
        operation?.cancel()
        operation = nil
    }

    private func updatePresentation() {
        let loaded = imageView.image != nil
        button.isHidden = revealed && !loaded
        label.isHidden = !revealed || loaded
        let fallback = failed ? L10n.text("Unable to Load Data") : String(localized: "Loading Image…")
        label.text = provider.alt.isEmpty ? fallback : "\(provider.alt)\n\(fallback)"
        let reveal = String(localized: "Reveal Image")
        button.setTitle(revealed ? nil : reveal, for: .normal)
        button.accessibilityLabel = revealed ? (provider.alt.isEmpty ? String(localized: "View Image") : provider.alt) : reveal
    }

    @objc private func tapped() {
        if !revealed {
            revealed = true
            updatePresentation()
            (superview as? NoteBodyTextView)?.loadImagesInViewport()
        } else if let controller = parentViewController,
                  let data = imageData ?? imageView.image?.sd_imageData() {
            let preview = ImagePreviewController()
            preview.imageData = data
            controller.present(preview, animated: true)
        }
    }

    // Do not reuse entries fetched under the gallery/emoji transport policy.
    private static let cacheKeyFilter = SDWebImageCacheKeyFilter { "kimis-body-image-v1:\($0.absoluteString)" }
    private static let requestModifier = SDWebImageDownloaderRequestModifier { sanitizedInlineImageRequest($0) }

    private static let downloader: SDWebImageDownloader = {
        // Reuse SDWebImage's manager/cache/decoder, scoping transport policy to post-body URLs.
        // The app's ATS configuration and attachment/emoji loader are deliberately unchanged.
        let config = SDWebImageDownloaderConfig()
        let session = URLSessionConfiguration.ephemeral
        session.httpShouldSetCookies = false
        session.httpCookieStorage = nil
        session.urlCredentialStorage = nil
        config.sessionConfiguration = session
        config.acceptableStatusCodes = IndexSet(integersIn: 200 ..< 300)
        config.operationClass = HTTPSImageDownloadOperation.self
        return SDWebImageDownloader(config: config)
    }()
}

func acceptsInlineImageURL(_ url: URL) -> Bool {
    url.scheme?.lowercased() == "https" && url.host?.isEmpty == false && url.user == nil && url.password == nil
}

private func sanitizedInlineImageRequest(_ request: URLRequest) -> URLRequest? {
    guard let url = request.url, acceptsInlineImageURL(url) else { return nil }
    var request = request
    request.httpShouldHandleCookies = false
    request.setValue(nil, forHTTPHeaderField: "Authorization")
    request.setValue(nil, forHTTPHeaderField: "Proxy-Authorization")
    request.setValue(nil, forHTTPHeaderField: "Cookie")
    return request
}

private final class HTTPSImageDownloadOperation: SDWebImageDownloaderOperation, @unchecked Sendable {
    // SDWebImage forwards this optional URLSession delegate selector to its operation.
    @objc(URLSession:task:willPerformHTTPRedirection:newRequest:completionHandler:)
    func validateRedirect(
        _: URLSession,
        task _: URLSessionTask,
        response _: HTTPURLResponse,
        request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void,
    ) {
        completionHandler(sanitizedInlineImageRequest(request))
    }
}
