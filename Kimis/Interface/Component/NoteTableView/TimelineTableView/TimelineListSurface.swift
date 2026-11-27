import ListViewKit
import Source
import UIKit

/// The ListViewKit backend mounts the same UIKit presenters as NoteTableView.
/// Feed state, selection routing, paging and status remain in TimelineFeedView.
@MainActor
final class TimelineListSurface {
    struct Row: Identifiable, Hashable {
        struct Key: Hashable {
            let noteID: NoteID?
            let kind: NoteCell.CellKind
        }

        enum ID: Hashable {
            case leadingSeparator
            case note(Key, occurrence: Int)
            case separator(after: Key, occurrence: Int)
            case footer
        }

        let id: ID
        let context: NoteCell.Context?
        let height: CGFloat
        let snapshotID: UUID?
        let connectors: Set<NoteCell.Context.ConnectorDirection>
        let noteCount: Int
        let updating: Bool

        @MainActor
        init(id: ID, context: NoteCell.Context) {
            self.id = id
            self.context = context
            height = context.cellHeight
            snapshotID = context.snapshot?.id
            connectors = context.connectors
            noteCount = 0
            updating = false
        }

        @MainActor
        init(noteCount: Int, updating: Bool) {
            id = .footer
            context = nil
            height = (noteCount > 0 ? FooterCountView.footerHeight : 0) + 100
            snapshotID = nil
            connectors = []
            self.noteCount = noteCount
            self.updating = updating
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.id == rhs.id && lhs.height == rhs.height && lhs.snapshotID == rhs.snapshotID
                && lhs.connectors == rhs.connectors && lhs.noteCount == rhs.noteCount && lhs.updating == rhs.updating
        }

        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    private let list = ListView<Row>()
    var scrollView: UIScrollView { list }
    var onSelect: ((NoteID) -> Void)?
    var visibleRows: [Int] { list.indicesForVisibleRows.filter { list.content[$0].context != nil } }
    var readerOwnsOffset: Bool { list.isScrollOffsetOwnedByUser }
    private var updating = false

    init() {
        list.backgroundColor = .clear
        list.rows {
            ListRow(NoteRow.self)
                .when { $0.context?.kind == .separator }
                .estimatedHeight(1)
                .height { row, _ in row.height }
                .configure { row, item, _ in
                    if let context = item.context { row.load(context, onSelect: nil) }
                }
            ListRow(NoteRow.self)
                .when { $0.context != nil }
                .estimatedHeight(140)
                .height { row, _ in row.height }
                .configure { [weak self] row, item, _ in
                    guard let context = item.context else { return }
                    row.load(context) { [weak self] in self?.onSelect?($0) }
                }
            ListRow(FooterRow.self)
                .estimatedHeight(FooterCountView.footerHeight + 100)
                .height { row, _ in row.height }
                .configure { row, item, _ in row.load(count: item.noteCount, updating: item.updating) }
        }
        list.apply([Row(noteCount: 0, updating: false)])
    }

    func apply(rows: [NoteCell.Context]) {
        var occurrences: [Row.Key: Int] = [:]
        var separatorOccurrences: [Row.Key: Int] = [:]
        var previousKey: Row.Key?
        var count = 0
        var items: [Row] = []
        items.reserveCapacity(rows.count + 1)
        for (index, context) in rows.enumerated() {
            if !context.kind.isSupplymentKind { count += 1 }
            let id: Row.ID
            if index == 0 {
                id = .leadingSeparator
            } else if context.kind == .separator, let previousKey {
                let occurrence = separatorOccurrences[previousKey, default: 0]
                separatorOccurrences[previousKey] = occurrence + 1
                id = .separator(after: previousKey, occurrence: occurrence)
            } else {
                let key = Row.Key(noteID: context.noteId, kind: context.kind)
                let occurrence = occurrences[key, default: 0]
                occurrences[key] = occurrence + 1
                id = .note(key, occurrence: occurrence)
                previousKey = key
            }
            items.append(Row(id: id, context: context))
        }
        items.append(Row(noteCount: count, updating: count > 0 && updating))
        list.apply(items, animated: false)
    }

    func setUpdating(_ updating: Bool) {
        guard self.updating != updating else { return }
        self.updating = updating
        if let footer = list.content.last, footer.noteCount > 0 {
            list.update(Row(noteCount: footer.noteCount, updating: updating))
        }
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
    private var presenter: NoteRowPresenter?
    private var kind: NoteCell.CellKind?
    private var noteID: NoteID?
    private var onSelect: ((NoteID) -> Void)?
    private lazy var tap = UITapGestureRecognizer(target: self, action: #selector(openNote))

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
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        tap.isEnabled = false
        noteID = nil
        onSelect = nil
        presenter?.prepareForReuse()
        accessibilityCustomActions = nil
    }

    func load(_ context: NoteCell.Context, onSelect: ((NoteID) -> Void)?) {
        if context.kind != kind {
            presenter?.prepareForReuse()
            presenter?.removeFromSuperview()
            let view = context.kind.presenter.init(frame: bounds)
            addSubview(view)
            presenter = view
            kind = context.kind
        }
        presenter?.load(data: context)
        noteID = context.noteId
        self.onSelect = onSelect
        tap.isEnabled = noteID != nil && onSelect != nil
        accessibilityCustomActions = tap.isEnabled ? [UIAccessibilityCustomAction(
            name: L10n.text("Open Note"), target: self, selector: #selector(accessibilityOpenNote),
        )] : nil
    }

    // Row navigation must not consume taps handled by media, text links, or buttons.
    func gestureRecognizer(_: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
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

    @objc private func openNote() { _ = accessibilityOpenNote() }

    @objc private func accessibilityOpenNote() -> Bool {
        guard let noteID, let onSelect else { return false }
        onSelect(noteID)
        return true
    }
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
        countLabel.text = count > 0 ? L10n.text("%d note(s)", count) : nil
        if count > 0, updating { progress.animate() } else { progress.stopAnimate() }
        setNeedsLayout()
    }
}
