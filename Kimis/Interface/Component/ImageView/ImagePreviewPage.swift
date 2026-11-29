//
//  ImagePreviewPage.swift
//  Kimis
//

import SDWebImage
import UIKit

final class ImagePreviewPage: UIView, UIScrollViewDelegate {
    private let item: ImagePreviewController.Item
    private let zoomScroll = UIScrollView()
    private let imageView = SDAnimatedImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let retry = UIButton(type: .system)
    private var operation: (any SDWebImageOperation)?
    private var requestID: UUID?
    private var didLoad = false
    private var lastSize: CGSize = .zero
    private var pinchInProgress = false
    private var doubleTapInProgress = false

    private(set) var originalData: Data?
    var standaloneImage: UIImage? { item.url == nil ? item.image : nil }
    var canShare: Bool { originalData != nil || standaloneImage != nil }
    var blocksPaging: Bool { zoomScroll.zoomScale > 1.01 || pinchInProgress || doubleTapInProgress }
    var pinchGestureRecognizer: UIPinchGestureRecognizer? { zoomScroll.pinchGestureRecognizer }
    var zoomChanged: (() -> Void)?
    var exportAvailabilityChanged: (() -> Void)?

    init(item: ImagePreviewController.Item, placeholder: UIImage?) {
        self.item = item
        super.init(frame: .zero)
        clipsToBounds = true
        zoomScroll.delegate = self
        zoomScroll.minimumZoomScale = 1
        zoomScroll.maximumZoomScale = 4
        zoomScroll.contentInsetAdjustmentBehavior = .never
        zoomScroll.showsHorizontalScrollIndicator = false
        zoomScroll.showsVerticalScrollIndicator = false
        zoomScroll.panGestureRecognizer.isEnabled = false
        addSubview(zoomScroll)

        imageView.image = item.image ?? placeholder ?? item.url.flatMap {
            SDImageCache.shared.imageFromMemoryCache(forKey: $0.absoluteString)
        }
        originalData = item.data
        imageView.contentMode = .scaleAspectFit
        imageView.isAccessibilityElement = true
        imageView.accessibilityTraits = .image
        imageView.accessibilityLabel = item.alt ?? String(localized: "Image")
        zoomScroll.addSubview(imageView)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(zoomTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        zoomScroll.addGestureRecognizer(doubleTap)
        imageView.accessibilityCustomActions = [UIAccessibilityCustomAction(name: String(localized: "Toggle Image Zoom"), target: self, selector: #selector(accessibilityToggleZoom))]

        spinner.color = .white
        addSubview(spinner)
        var configuration = UIButton.Configuration.filled()
        configuration.baseBackgroundColor = UIColor(white: 0.18, alpha: 0.95)
        configuration.baseForegroundColor = .white
        configuration.image = UIImage(systemName: "arrow.clockwise")
        configuration.imagePadding = 8
        configuration.title = NSLocalizedString("Retry", comment: "Button to retry loading a failed request")
        retry.configuration = configuration
        retry.accessibilityHint = NSLocalizedString("Unable to load data", comment: "Error toast when image preview data cannot be loaded")
        retry.isHidden = true
        retry.addTarget(self, action: #selector(loadIfNeeded), for: .touchUpInside)
        addSubview(retry)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    deinit { operation?.cancel() }

    func addAccessibilityAction(_ name: String, perform: @escaping () -> Bool) {
        let action = UIAccessibilityCustomAction(name: name) { _ in perform() }
        imageView.accessibilityCustomActions?.append(action)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != lastSize {
            lastSize = bounds.size
            zoomScroll.setZoomScale(1, animated: false)
            zoomScroll.frame = bounds
            fitImage()
        }
        spinner.center = CGPoint(x: bounds.midX, y: bounds.midY)
        retry.sizeToFit()
        retry.center = spinner.center
    }

    private func fitImage() {
        let fit: CGSize
        if let size = imageView.image?.size, size.width > 0, size.height > 0 {
            let scale = min(bounds.width / size.width, bounds.height / size.height)
            fit = CGSize(width: size.width * scale, height: size.height * scale)
        } else {
            fit = bounds.size
        }
        imageView.frame = CGRect(origin: .zero, size: fit)
        zoomScroll.contentSize = fit
        zoomScroll.contentOffset = .zero
        centerImage()
    }

    private func centerImage() {
        // Center the rendered image in the viewport itself, without carrying an
        // inset-derived scroll offset across layout, image replacement or zoom.
        let size = zoomScroll.bounds.size
        let imageSize = imageView.frame.size
        imageView.center = CGPoint(x: max(size.width, imageSize.width) / 2, y: max(size.height, imageSize.height) / 2)
    }

    @objc func loadIfNeeded() {
        guard !didLoad, requestID == nil, let url = item.url else { return }
        let id = UUID()
        requestID = id
        retry.isHidden = true
        spinner.startAnimating()
        let pending = SDWebImageManager.shared.loadImage(
            with: url,
            options: [.retryFailed, .scaleDownLargeImages, .queryMemoryData],
            context: [.animatedImageClass: SDAnimatedImage.self],
            progress: nil,
        ) { [weak self] image, data, _, _, finished, _ in
            guard let self, finished, self.requestID == id else { return }
            self.requestID = nil
            self.operation = nil
            self.spinner.stopAnimating()
            self.retry.isHidden = image != nil
            guard let image else { return }
            self.didLoad = true
            self.originalData = data ?? (image as? SDAnimatedImage)?.animatedImageData
            let previousAspect = self.imageView.image.map { $0.size.width / $0.size.height }
            let nextAspect = image.size.width / image.size.height
            self.imageView.image = image
            if previousAspect.map({ abs($0 - nextAspect) > 0.01 }) ?? true {
                self.zoomScroll.setZoomScale(1, animated: false)
                self.fitImage()
            }
            self.exportAvailabilityChanged?()
        }
        if requestID == id { operation = pending }
    }

    func viewForZooming(in _: UIScrollView) -> UIView? { imageView.image == nil ? nil : imageView }

    func scrollViewWillBeginZooming(_: UIScrollView, with _: UIView?) {
        pinchInProgress = true
        zoomChanged?()
    }

    func scrollViewDidZoom(_: UIScrollView) {
        centerImage()
        let isZoomed = zoomScroll.zoomScale > 1.01
        if zoomScroll.panGestureRecognizer.isEnabled != isZoomed { zoomScroll.panGestureRecognizer.isEnabled = isZoomed }
        zoomChanged?()
    }

    func scrollViewDidEndZooming(_: UIScrollView, with _: UIView?, atScale _: CGFloat) {
        pinchInProgress = false
        doubleTapInProgress = false
        if zoomScroll.zoomScale == zoomScroll.minimumZoomScale { zoomScroll.contentOffset = .zero }
        scrollViewDidZoom(zoomScroll)
    }

    @objc private func zoomTapped(_ gesture: UITapGestureRecognizer) { toggleZoom(at: gesture.location(in: imageView)) }

    @objc private func accessibilityToggleZoom() -> Bool {
        guard imageView.image != nil else { return false }
        toggleZoom(at: CGPoint(x: imageView.bounds.midX, y: imageView.bounds.midY))
        return true
    }

    private func toggleZoom(at point: CGPoint) {
        guard imageView.image != nil, !pinchInProgress, !doubleTapInProgress else { return }
        doubleTapInProgress = true
        zoomChanged?()
        if zoomScroll.zoomScale > 1.01 {
            zoomScroll.setZoomScale(1, animated: true)
        } else {
            let width = zoomScroll.bounds.width / 2
            let height = zoomScroll.bounds.height / 2
            zoomScroll.zoom(to: CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height), animated: true)
        }
    }
}
