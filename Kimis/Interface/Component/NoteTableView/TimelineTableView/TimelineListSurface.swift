import ListViewKit
import Source
import UIKit

/// The ListViewKit backend mounts the same UIKit presenters as NoteTableView.
/// Feed state, selection routing, paging and status remain in TimelineFeedView.
@MainActor
final class TimelineListSurface {
    struct Row: Identifiable, Hashable {
        enum ID: Hashable {
            case node(NoteCell.Context.TimelineID)
            case footer
        }

        let id: ID
        // Match ListViewKit 4.5's geometry normalization. A content-only
        // change, or a subpixel change to the same height, is not a layout diff.
        let height: CGFloat

        init(id: ID, height: CGFloat) {
            self.id = id
            self.height = height.isFinite ? ceil(max(0, height)) : 0
        }
    }

    private static let emptyFooterHeight: CGFloat = 100
    private static let contentFooterHeight = FooterCountView.footerHeight + emptyFooterHeight
    private let list = ListView<Row>()
    var scrollView: UIScrollView { list }
    var onSelect: ((NoteID) -> Void)?
    var visibleRows: [Int] { list.indicesForVisibleRows.filter { list.content[$0].id != .footer } }
    var readerOwnsOffset: Bool { list.isScrollOffsetOwnedByUser }
    private var contextsByID: [Row.ID: NoteCell.Context] = [:]
    private var noteCount = 0
    private var updating = false

    init() {
        list.backgroundColor = .clear
        list.rows {
            // 4.5 only accepts a constant estimate per registration. Give
            // fixed-height rows their exact seed; all note rows return their
            // precomputed height from .height without creating a view.
            noteRows(withEstimate: 1) { $0.height == 1 && $0.id != .footer }
            noteRows(withEstimate: 30) { $0.height == 30 && $0.id != .footer }
            noteRows(withEstimate: 140) { $0.id != .footer }
            footerRows(withHeight: Self.emptyFooterHeight)
            footerRows(withHeight: Self.contentFooterHeight)
        }
        list.apply([Row(id: .footer, height: Self.emptyFooterHeight)])
    }

    private func noteRows(withEstimate estimate: CGFloat, when matches: @escaping @MainActor (Row) -> Bool) -> ListRow<Row, NoteRow> {
        ListRow(NoteRow.self)
            .when(matches)
            .estimatedHeight(estimate)
            .height { item, _ in item.height }
            .configure { [weak self] view, item, _ in self?.configure(view, for: item.id) }
    }

    private func footerRows(withHeight height: CGFloat) -> ListRow<Row, FooterRow> {
        ListRow(FooterRow.self)
            .when { $0.id == .footer && $0.height == height }
            .estimatedHeight(height)
            .height { item, _ in item.height }
            .configure { [weak self] row, _, _ in self?.configure(row) }
    }

    func apply(rows: [NoteCell.Context]) {
        var count = 0
        var items: [Row] = []
        var contexts: [Row.ID: NoteCell.Context] = [:]
        items.reserveCapacity(rows.count + 1)
        contexts.reserveCapacity(rows.count)
        for context in rows {
            if !context.kind.isSupplymentKind { count += 1 }
            guard let timelineID = context.timelineID else {
                assertionFailure("Timeline rows must have a node-local identity")
                continue
            }
            let id = Row.ID.node(timelineID)
            items.append(Row(id: id, height: context.cellHeight))
            contexts[id] = context
        }
        noteCount = count
        contextsByID = contexts
        items.append(Row(id: .footer, height: count > 0 ? Self.contentFooterHeight : Self.emptyFooterHeight))
        list.apply(items, animated: false)

        // ListViewKit invalidates heights whenever an Item changes. Keep that
        // equality geometry-only; mounting reads the latest presentation here,
        // and only the mounted rows with changed content need reconfiguration.
        for view in list.visibleRowViews {
            if let row = view as? NoteRow, let id = row.representedID {
                configure(row, for: id)
            } else if let footer = view as? FooterRow {
                configure(footer)
            }
        }
    }

    func forEachMountedPresenter(_ action: (NoteRowPresenter) -> Void) {
        for case let row as NoteRow in list.visibleRowViews {
            if let presenter = row.presenter { action(presenter) }
        }
    }

    func refreshImageVisibility() {
        for case let row as NoteRow in list.visibleRowViews { row.refreshImageVisibility() }
    }

    private func configure(_ row: NoteRow, for id: Row.ID) {
        guard let context = contextsByID[id] else { return }
        row.load(context, id: id) { [weak self] in self?.onSelect?($0) }
    }

    private func configure(_ row: FooterRow) {
        row.load(count: noteCount, updating: noteCount > 0 && updating)
    }

    func setUpdating(_ updating: Bool) {
        guard self.updating != updating else { return }
        self.updating = updating
        if let footer = list.rowView(for: .footer) as? FooterRow { configure(footer) }
    }

    func rowRect(at index: Int) -> CGRect { list.rectForRow(at: index) }

    func settleRow(at index: Int) {
        guard !list.indicesForVisibleRows.contains(index) else { return }
        // 4.5 measures the viewport synchronously and offscreen rows in slices.
        // Bring the target into the measured region before adding its intra-row offset.
        list.scrollToRow(at: index, at: .top, animated: false)
        list.layoutIfNeeded()
    }
}

private final class NoteRow: ListRowView, UIGestureRecognizerDelegate {
    private(set) var presenter: NoteRowPresenter?
    private(set) var representedID: TimelineListSurface.Row.ID?
    private var revision: NoteCell.Context.TimelineRevision?
    private var kind: NoteCell.CellKind?
    private var noteID: NoteID?
    private var onSelect: ((NoteID) -> Void)?
    private lazy var tap = StrictTapGestureRecognizer(target: self, action: #selector(openNote))
    private lazy var openNoteElement: OpenNoteAccessibilityElement = {
        let element = OpenNoteAccessibilityElement(accessibilityContainer: self)
        element.isAccessibilityElement = true
        element.accessibilityTraits = .button
        element.accessibilityLabel = NSLocalizedString("Open Note", comment: "Accessibility action to open a note")
        element.activate = { [weak self] in self?.selectNote() ?? false }
        return element
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = false
        tap.delegate = self
        addGestureRecognizer(tap)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        presenter?.frame = bounds
        if tap.isEnabled { openNoteElement.accessibilityFrameInContainerSpace = bounds }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        tap.isEnabled = false
        representedID = nil
        revision = nil
        noteID = nil
        onSelect = nil
        presenter?.prepareForReuse()
        accessibilityElements = nil
    }

    func load(_ context: NoteCell.Context, id: TimelineListSurface.Row.ID, onSelect: ((NoteID) -> Void)?) {
        guard representedID != id || revision != context.timelineRevision else { return }
        let identityChanged = representedID != id
        representedID = id
        revision = context.timelineRevision
        if context.kind != kind {
            presenter?.prepareForReuse()
            presenter?.removeFromSuperview()
            let view = context.kind.presenter.init(frame: bounds)
            addSubview(view)
            presenter = view
            kind = context.kind
        } else if identityChanged {
            presenter?.prepareForReuse()
        }
        presenter?.load(data: context)
        presenter?.setDisplaying(true)
        noteID = context.noteId
        self.onSelect = onSelect
        tap.isEnabled = noteID != nil && onSelect != nil
        if let presenter, tap.isEnabled {
            openNoteElement.accessibilityFrameInContainerSpace = bounds
            // Keep the note's links, controls, CW and media independently focusable.
            accessibilityElements = [presenter, openNoteElement]
        } else {
            accessibilityElements = nil
        }
    }

    func refreshImageVisibility() { presenter?.refreshImageVisibility() }

    // Row navigation must not consume taps handled by media, text links, or buttons,
    // nor turn a catch/drag on the timeline pager into a row open on finger lift.
    func gestureRecognizer(_: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if enclosingTimelinePager?.isMoving == true { return false }
        var hit = touch.view
        while let view = hit, view !== self {
            if view is UIControl || view is UIScrollView || view.interactions.contains(where: { $0 is UIContextMenuInteraction }) {
                return false
            }
            if view.gestureRecognizers?.contains(where: { $0.isEnabled && $0 is UITapGestureRecognizer }) == true { return false }
            hit = view.superview
        }
        return true
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
        isTimelineScrollPan(other)
    }

    @objc private func openNote() {
        guard enclosingTimelinePager?.isMoving != true else { return }
        _ = selectNote()
    }

    private func selectNote() -> Bool {
        guard let noteID, let onSelect else { return false }
        onSelect(noteID)
        return true
    }
}

private final class OpenNoteAccessibilityElement: UIAccessibilityElement {
    var activate: (() -> Bool)?

    override func accessibilityActivate() -> Bool { activate?() ?? false }
}

private final class FooterRow: ListRowView {
    private let countLabel = UILabel()
    private let progress = ProgressFooterView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        countLabel.textAlignment = .center
        countLabel.textColor = .systemBlackAndWhite.withAlphaComponent(0.25)
        countLabel.font = .rounded(ofSize: 12, weight: .semibold)
        addSubview(countLabel)
        addSubview(progress)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        countLabel.text = nil
        progress.stopAnimate()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let countHeight = countLabel.text == nil ? 0 : FooterCountView.footerHeight
        countLabel.frame = CGRect(x: 12, y: 0, width: max(0, bounds.width - 24), height: countHeight)
        progress.frame = CGRect(x: 0, y: countHeight, width: bounds.width, height: progress.intrinsicContentSize.height)
    }

    func load(count: Int, updating: Bool) {
        countLabel.text = count > 0 ? String.localizedStringWithFormat(NSLocalizedString("%lld notes", comment: "Pluralized count of notes"), Int64(count)) : nil
        if count > 0, updating { progress.animate() } else { progress.stopAnimate() }
        setNeedsLayout()
    }
}

/// No idle control or label. Both surfaces mount this same network indicator.
final class TimelineGapPresenter: NoteRowPresenter {
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var gapID: UUID?

    required init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        spinner.color = .secondaryLabel
        spinner.hidesWhenStopped = true
        spinner.accessibilityIdentifier = "TimelineGapSpinner"
        spinner.accessibilityLabel = NSLocalizedString("Loading timeline", comment: "Accessibility label while the timeline loads")
        spinner.isAccessibilityElement = true
        container.addSubview(spinner)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        spinner.center = CGPoint(x: container.bounds.midX, y: container.bounds.midY)
        refreshSpinner()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        gapID = nil
        spinner.stopAnimating()
    }

    override func load(data: NoteCell.Context) {
        super.load(data: data)
        gapID = data.timelineGap?.id
        refreshSpinner()
    }

    func refreshSpinner() {
        var ancestor = superview
        while let view = ancestor {
            if let feed = view as? TimelineFeedView {
                if let gapID, feed.showsGapSpinner(for: gapID) { spinner.startAnimating() }
                else { spinner.stopAnimating() }
                return
            }
            ancestor = view.superview
        }
        spinner.stopAnimating()
    }
}
