//
//  TextParser+Image.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/10.
//

import Foundation
import SDWebImage
import UIKit

private let placeholder = UIImage(
    color: .gray.withAlphaComponent(0.5),
    size: .init(width: 50, height: 50),
)
.withRoundedCorners(radius: 8)

extension TextParser {
    final class ImageAttachment: TextViewAttachment {
        private let target: UIImage

        init(image: UIImage, size: CGSize) {
            target = image
            super.init(layoutBounds: CGRect(x: 0, y: -2, width: size.width, height: size.height))
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func makeView() -> UIView {
            let view = UIImageView(image: target)
            view.contentMode = .scaleAspectFit
            view.layer.minificationFilter = .trilinear
            return view
        }
    }

    final class RemoteImageAttachment: TextViewAttachment {
        private let url: URL
        private let cornerRadius: CGFloat

        init(url: URL, size: CGSize, cornerRadius: CGFloat = 0) {
            self.url = url
            self.cornerRadius = cornerRadius
            super.init(layoutBounds: CGRect(x: 0, y: -2, width: size.width, height: size.height))
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func makeView() -> UIView {
            let view = NoteRemoteImageView(url: url, placeholder: placeholder)
            view.contentMode = .scaleAspectFit
            view.layer.minificationFilter = .trilinear
            view.clipsToBounds = true
            view.layer.cornerRadius = cornerRadius
            return view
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
final class NoteInlineImageAttachment: TextViewAttachment {
    fileprivate let url: URL
    fileprivate let alt: String
    fileprivate let requiresReveal: Bool

    init(url: URL, alt: String, width: CGFloat, requiresReveal: Bool) {
        self.url = url
        self.alt = alt
        self.requiresReveal = requiresReveal
        super.init(layoutBounds: CGRect(x: 0, y: 0, width: width, height: width * 9 / 16))
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func makeView() -> UIView {
        NoteInlineImageView(attachment: self)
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
        let previousImages = laidOutImages
        laidOutImages = subviews.compactMap {
            guard let image = $0 as? NoteInlineImageView else { return nil }
            let visible = !image.isHidden && bounds.intersects(image.frame)
            image.alpha = visible ? 1 : 0
            return visible ? image : nil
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
    private let attachment: NoteInlineImageAttachment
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

    init(attachment: NoteInlineImageAttachment) {
        self.attachment = attachment
        revealed = !attachment.requiresReveal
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
            with: attachment.url,
            options: [.scaleDownLargeImages, .queryMemoryData],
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
        let fallback = failed ? NSLocalizedString("Unable to load data", comment: "Error toast when image preview data cannot be loaded") : String(localized: "Loading Image…")
        label.text = attachment.alt.isEmpty ? fallback : "\(attachment.alt)\n\(fallback)"
        let reveal = String(localized: "Reveal Image")
        button.setTitle(revealed ? nil : reveal, for: .normal)
        button.accessibilityLabel = revealed ? (attachment.alt.isEmpty ? String(localized: "View Image") : attachment.alt) : reveal
    }

    @objc private func tapped() {
        if !revealed {
            revealed = true
            updatePresentation()
            (superview as? NoteBodyTextView)?.loadImagesInViewport()
        } else if let controller = parentViewController,
                  let image = imageView.image {
            let preview = ImagePreviewController(
                items: [.init(url: nil, image: image, data: imageData, alt: attachment.alt.isEmpty ? nil : attachment.alt)],
                returnFocus: { [weak self] in self?.window != nil ? self?.button : nil },
            )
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
