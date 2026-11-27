import Combine
import SnapKit
import Source
import UIKit

/// A passive overlay inside the feed viewport. The table still handles scrolling and pull to refresh.
final class TimelineFeedStatusView: UIView {
    private let skeleton = TimelineLoadingSkeleton()
    private let message = UILabel()
    private var subscription: AnyCancellable?

    init(table: TimelineTableView) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        clipsToBounds = true

        addSubview(skeleton)
        skeleton.snp.makeConstraints { $0.edges.equalToSuperview() }

        message.font = .preferredFont(forTextStyle: .body)
        message.adjustsFontForContentSizeCategory = true
        message.textColor = .secondaryLabel
        message.textAlignment = .center
        message.numberOfLines = 0
        addSubview(message)
        message.snp.makeConstraints { make in
            make.center.equalToSuperview()
            make.leading.greaterThanOrEqualToSuperview().offset(16)
            make.trailing.lessThanOrEqualToSuperview().inset(16)
        }

        // Do not flash placeholders in front of cached rows while the first table snapshot is built.
        let hasInitialContent = !table.timeline.obtainDataSource().nodes.isEmpty
        update(state: table.timeline.latestFetchState, rows: table.patchResult, hasInitialContent: hasInitialContent)
        table.progressIndicator.isHidden = table.patchResult.context.isEmpty
        subscription = table.timeline.$latestFetchState
            .removeDuplicates()
            .combineLatest(table.$patchResult.removeDuplicates(), table.$defersPagerUpdates)
            // Read the committed state after @Published's willSet, and keep the overlay stable during a swipe.
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak table] _ in
                guard let table, !table.defersPagerUpdates else { return }
                let rows = table.patchResult
                self?.update(state: table.timeline.latestFetchState, rows: rows, hasInitialContent: hasInitialContent)
                table.progressIndicator.isHidden = rows.context.isEmpty
            }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    private func update(state: TimelineSource.LatestFetchState, rows: TimelineTableView.PatchReuslt, hasInitialContent: Bool) {
        let hasPendingContent: Bool
        if case let .content(throughPatch) = state {
            hasPendingContent = rows.order < throughPatch
        } else {
            hasPendingContent = hasInitialContent && rows.order == TimelineTableView.initialPatchOrder
        }
        if !rows.context.isEmpty || hasPendingContent {
            isHidden = true
            return
        }

        let text: String?
        switch state {
        case .loading: text = nil
        case .empty: text = L10n.text("No data")
        case .failed: text = L10n.text("Could not load timeline")
        case .noVisibleNotes, .content: text = L10n.text("No visible posts")
        }
        skeleton.isHidden = text != nil
        message.text = text
        message.isHidden = text == nil
        isHidden = false
    }
}

private final class TimelineLoadingSkeleton: UIView {
    init() {
        super.init(frame: .zero)
        isOpaque = false
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityLabel = L10n.text("Loading timeline")
        accessibilityTraits = .staticText
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func draw(_: CGRect) {
        let padding = IH.preferredPadding(usingWidth: bounds.width)
        let avatarSize: CGFloat = 36
        let textInset = padding + avatarSize + 12
        let length = bounds.width - textInset - padding
        guard length > 0 else { return }
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft

        func drawShape(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, radius: CGFloat) {
            let minX = rtl ? bounds.width - x - width : x
            let rect = CGRect(x: minX, y: y, width: width, height: height)
            UIBezierPath(roundedRect: rect, cornerRadius: radius).fill()
        }

        UIColor.tertiarySystemFill.setFill()
        for row in 0 ..< 4 {
            let y = padding + CGFloat(row) * 90
            guard y + 57 <= bounds.height else { break }
            drawShape(x: padding, y: y, width: avatarSize, height: avatarSize, radius: avatarSize / 2)
            drawShape(x: textInset, y: y + 3, width: length * 0.36, height: 12, radius: 6)
            drawShape(x: textInset, y: y + 26, width: length * 0.94, height: 9, radius: 4.5)
            drawShape(x: textInset, y: y + 43, width: length * (row.isMultiple(of: 2) ? 0.68 : 0.81), height: 9, radius: 4.5)
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        setNeedsDisplay()
    }
}
