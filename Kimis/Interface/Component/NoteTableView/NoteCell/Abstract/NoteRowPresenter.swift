import UIKit

@MainActor
protocol NoteRowImageConsumer: AnyObject {
    func noteRowImageVisibilityChanged()
}

extension UIView {
    var noteRowPresenter: NoteRowPresenter? {
        var ancestor = superview
        while let view = ancestor {
            if let presenter = view as? NoteRowPresenter { return presenter }
            ancestor = view.superview
        }
        return nil
    }

    /// Unmanaged consumers (for example profile and Drive images) keep their
    /// existing loading policy. Only the note row opts into this lifecycle.
    var allowsNoteRowImageLoad: Bool {
        guard let presenter = noteRowPresenter else { return true }
        guard presenter.imagesVisible else { return false }
        var ancestor: UIView? = self
        while let view = ancestor, view !== presenter {
            if view.isHidden || view.alpha <= 0.01 { return false }
            ancestor = view.superview
        }
        return true
    }
}

/// Owns the rendered note, connectors and their interactions, independent of
/// the scroll view that mounts and reuses it.
class NoteRowPresenter: UIView {
    let container = UIView()
    private var isDisplaying = false
    private var gapRevealMask: CALayer?
    private(set) var timelineID: NoteCell.Context.TimelineID?
    private(set) var imagesVisible = false
    private var viewportObservations: [NSKeyValueObservation] = []

    required override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(container)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = IH.containerWidth(usingWidth: bounds.width)
        container.frame = CGRect(x: (bounds.width - width) / 2, y: 0, width: width, height: bounds.height)
        refreshImageVisibility()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        observeViewport()
    }

    func setDisplaying(_ displaying: Bool) {
        guard displaying != isDisplaying else { return }
        isDisplaying = displaying
        observeViewport()
    }

    private func observeViewport() {
        viewportObservations.removeAll()
        if isDisplaying, window != nil {
            var ancestor = superview
            while let view = ancestor {
                if let scrollView = view as? UIScrollView {
                    viewportObservations.append(scrollView.observe(\.contentOffset) { [weak self] _, _ in
                        self?.refreshImageVisibility()
                    })
                }
                ancestor = view.superview
            }
        }
        refreshImageVisibility()
    }

    func refreshImageVisibility() {
        let visible = isDisplaying && intersectsViewport()
        guard visible != imagesVisible else { return }
        imagesVisible = visible
        func notify(_ view: UIView) {
            if let consumer = view as? NoteRowImageConsumer { consumer.noteRowImageVisibilityChanged() }
            view.subviews.forEach(notify)
        }
        notify(self)
    }

    private func intersectsViewport() -> Bool {
        guard let window else { return false }
        var visibleRect = convert(bounds, to: window).intersection(window.bounds)
        var ancestor: UIView? = self
        while let view = ancestor {
            if view.isHidden || view.alpha <= 0.01 { return false }
            if let feed = view as? TimelineFeedView, !feed.allowsRowImages { return false }
            if view.clipsToBounds || view is UIScrollView {
                visibleRect = visibleRect.intersection(view.convert(view.bounds, to: window))
            }
            if visibleRect.isEmpty { return false }
            if view === window { break }
            ancestor = view.superview
        }
        return true
    }

    func prepareForReuse() {
        setDisplaying(false)
        clearGapReveal()
        timelineID = nil
        setNeedsLayout()
    }

    func load(data: NoteCell.Context) {
        timelineID = data.timelineID
        setNeedsLayout()
    }

    /// Reveal the new content without animating its row geometry or moving its neighbors.
    func revealFromGap(fromBottom: Bool, delay: CFTimeInterval) {
        clearGapReveal()
        guard bounds.height > 0, layer.mask == nil else { return }
        let mask = CALayer()
        // Leave horizontal room for content that intentionally extends outside the presenter.
        mask.bounds = bounds.insetBy(dx: -32, dy: 0)
        mask.anchorPoint = CGPoint(x: 0.5, y: fromBottom ? 1 : 0)
        mask.position = CGPoint(x: bounds.midX, y: fromBottom ? bounds.maxY : bounds.minY)
        mask.backgroundColor = UIColor.black.cgColor
        gapRevealMask = mask
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self, weak mask] in
            if let self, let mask, gapRevealMask === mask { clearGapReveal() }
        }
        layer.mask = mask
        let reveal = CABasicAnimation(keyPath: "bounds.size.height")
        reveal.fromValue = 0
        reveal.toValue = mask.bounds.height
        reveal.beginTime = mask.convertTime(CACurrentMediaTime(), from: nil) + delay
        reveal.duration = 0.18
        reveal.fillMode = .backwards
        reveal.timingFunction = CAMediaTimingFunction(name: .easeOut)
        mask.add(reveal, forKey: "timelineGapReveal")
        CATransaction.commit()
    }

    private func clearGapReveal() {
        guard let mask = gapRevealMask else { return }
        gapRevealMask = nil
        if layer.mask === mask { layer.mask = nil }
    }
}
