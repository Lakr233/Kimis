import Combine
import SnapKit
import Source
import UIKit

/// The empty feed overlay passes touches through except on the older-posts button.
final class TimelineFeedStatusView: UIView {
    private let skeleton = TimelineLoadingSkeleton()
    private let message = UILabel()
    private let older = UIButton(type: .system)
    private weak var table: TimelineFeedView?
    private var subscription: AnyCancellable?
    private let hasInitialContent: Bool
    private var coversFirstFrame = false
    private(set) var hasTerminalStatus = false
    var onTerminalStatus: (() -> Void)?

    init(table: TimelineFeedView) {
        hasInitialContent = !table.timeline.obtainDataSource().nodes.isEmpty
        super.init(frame: .zero)
        self.table = table
        clipsToBounds = true

        addSubview(skeleton)
        skeleton.snp.makeConstraints { $0.edges.equalToSuperview() }

        message.font = .preferredFont(forTextStyle: .body)
        message.adjustsFontForContentSizeCategory = true
        message.textColor = .secondaryLabel
        message.textAlignment = .center
        message.numberOfLines = 0
        var configuration = UIButton.Configuration.tinted()
        configuration.title = NSLocalizedString("Load Older Posts", comment: "Button to load older posts in the timeline")
        older.configuration = configuration
        older.titleLabel?.adjustsFontForContentSizeCategory = true
        older.accessibilityIdentifier = "TimelineLoadOlderPosts"
        older.addTarget(self, action: #selector(loadOlder), for: .touchUpInside)
        older.snp.makeConstraints { $0.height.greaterThanOrEqualTo(44).priority(999) }

        let status = UIStackView(arrangedSubviews: [message, older])
        status.axis = .vertical
        status.alignment = .center
        status.spacing = 12
        addSubview(status)
        status.snp.makeConstraints { make in
            make.center.equalToSuperview()
            make.leading.greaterThanOrEqualToSuperview().offset(16)
            make.trailing.lessThanOrEqualToSuperview().inset(16)
        }

        update(table: table)
        subscription = table.timeline.$latestFetchState
            .removeDuplicates()
            .combineLatest(table.$patchResult.removeDuplicates(), table.$defersPagerUpdates, table.timeline.$updating.removeDuplicates())
            // Read the committed state after @Published's willSet. Keep the
            // overlay stable during a swipe unless the first rows have arrived.
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak table] _ in
                guard let table, !table.defersPagerUpdates || !table.context.isEmpty else { return }
                self?.update(table: table)
            }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    func setFirstFrameCovered(_ covered: Bool) {
        coversFirstFrame = covered
        backgroundColor = covered ? .platformBackground : .clear
        if let table { update(table: table) }
        if !covered { layoutIfNeeded() }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // The pager still receives swipes; hidden row controls do not receive taps.
        if coversFirstFrame { return super.hitTest(point, with: event) }
        guard !isHidden, !older.isHidden, older.isEnabled else { return nil }
        return older.hitTest(older.convert(point, from: self), with: event)
    }

    @objc private func loadOlder() {
        table?.loadOlderFromEmptyFeed()
    }

    private func update(table: TimelineFeedView) {
        let state = table.timeline.latestFetchState
        let rows = table.patchResult
        let hasPendingContent: Bool
        if case let .content(throughPatch) = state {
            hasPendingContent = rows.order < throughPatch
        } else {
            hasPendingContent = hasInitialContent && rows.order == TimelineFeedView.initialPatchOrder
        }
        let hasCommittedRows = !rows.context.isEmpty
        let text: String?
        switch state {
        case .loading: text = nil
        case .empty: text = NSLocalizedString("No data", comment: "Empty timeline state")
        case .failed: text = NSLocalizedString("Could not load timeline", comment: "Timeline error state")
        case .noVisibleNotes, .content: text = NSLocalizedString("No visible posts", comment: "Timeline state when all available posts are filtered out")
        }
        // Pending content delays terminal status, but cannot replace the skeleton.
        hasTerminalStatus = !hasCommittedRows && !hasPendingContent && text != nil
        if coversFirstFrame {
            // Cached and cold launches both keep the skeleton until the first-frame handoff.
            skeleton.isHidden = false
            message.isHidden = true
            older.isHidden = true
            isHidden = false
            if hasTerminalStatus { onTerminalStatus?() }
            return
        }
        if hasCommittedRows {
            isHidden = true
            return
        }
        older.isHidden = !hasTerminalStatus || !table.timeline.canLoadOlderFromEmptyFeed(throughPatch: rows.order)
        older.isEnabled = !table.timeline.updating
        skeleton.isHidden = hasTerminalStatus
        message.text = text
        message.isHidden = !hasTerminalStatus
        isHidden = false
    }
}

private final class TimelineLoadingSkeleton: UIView {
    init() {
        super.init(frame: .zero)
        isOpaque = false
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityLabel = NSLocalizedString("Loading timeline", comment: "Accessibility label while the timeline loads")
        accessibilityTraits = .staticText
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func draw(_: CGRect) {
        #if targetEnvironment(macCatalyst)
            let columnWidth = IH.containerWidth(usingWidth: bounds.width)
            let columnOrigin = (bounds.width - columnWidth) / 2
        #else
            let columnWidth = bounds.width
            let columnOrigin: CGFloat = 0
        #endif
        let padding = IH.preferredPadding(usingWidth: columnWidth)
        let avatarSize: CGFloat = 36
        let textInset = padding + avatarSize + 12
        let length = columnWidth - textInset - padding
        guard length > 0 else { return }
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft

        func drawShape(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, radius: CGFloat) {
            let minX = rtl ? bounds.width - (columnOrigin + x) - width : columnOrigin + x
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
