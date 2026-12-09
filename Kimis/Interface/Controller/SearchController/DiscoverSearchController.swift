import Combine
import Module
import Source
import UIKit

/// The Discover tab uses the same landing and search behavior as the sidebar.
final class DiscoverSearchController: SearchController {}

@MainActor
final class SearchDiscoverLanding: NSObject {
    private enum Section: Int, CaseIterable {
        case controls, trending, popularUsers

        var title: String {
            switch self {
            case .controls: ""
            case .trending: NSLocalizedString("Trending", comment: "Navigation title and section header for trending content")
            case .popularUsers: NSLocalizedString("Popular Users", comment: "Discover section heading for popular users")
            }
        }

        var emptyMessage: String {
            switch self {
            case .controls: ""
            case .trending: NSLocalizedString("No Trending Hashtags", comment: "Empty state footer when there are no trending hashtags")
            case .popularUsers: NSLocalizedString("No Users", comment: "Empty state footer when a user list is empty")
            }
        }
    }

    private enum Item: Hashable {
        case controls
        case topic(String)
        case user(String)
        case status(Section)

        var destination: (ControllerRouting.RoutingTag, String)? {
            switch self {
            case let .topic(tag): (.hashtag, tag)
            case let .user(id): (.user, id)
            case .controls, .status: nil
            }
        }
    }

    private let controls: UIView?
    private let activeSections: [Section]
    private var controlsHeight: CGFloat = 56
    var onSelect: ((ControllerRouting.RoutingTag, String) -> Void)?
    var onUpdate: (() -> Void)?

    private weak var source: Source?
    private var generation = UUID()
    private var trendingSubscription: AnyCancellable?
    private var topics: [String: Trending] = [:]
    private var users: [String: UserProfile] = [:]
    private var loadingTopics = true
    private var loadingUsers = true

    var isLoading: Bool { loadingTopics || loadingUsers }

    private let controlsRegistration = UICollectionView.CellRegistration<ControlsCell, UIView> { cell, _, controls in
        cell.host(controls)
    }
    private let topicRegistration = UICollectionView.CellRegistration<TrendingList.TopicCell, Trending> { cell, _, topic in
        cell.configure(tag: topic.tag, usersCount: topic.usersCount)
    }
    private let userRegistration = UICollectionView.CellRegistration<PopularUserCell, UserProfile> { cell, _, user in
        cell.configure(user: user)
    }
    private let statusRegistration = UICollectionView.CellRegistration<StatusCell, Section> { cell, _, section in
        cell.label.text = section.emptyMessage
    }
    private let headerRegistration = UICollectionView.SupplementaryRegistration<Header>(elementKind: UICollectionView.elementKindSectionHeader) { _, _, _ in }

    private lazy var dataSource: UICollectionViewDiffableDataSource<Section, Item> = {
        let dataSource = UICollectionViewDiffableDataSource<Section, Item>(collectionView: collectionView) { [weak self] collectionView, indexPath, item in
            self?.makeCell(in: collectionView, at: indexPath, for: item)
        }
        dataSource.supplementaryViewProvider = { [weak self] collectionView, _, indexPath in
            guard let self, let section = self.dataSource.sectionIdentifier(for: indexPath.section) else { return nil }
            let header = collectionView.dequeueConfiguredReusableSupplementary(using: self.headerRegistration, for: indexPath)
            header.label.text = section.title
            return header
        }
        return dataSource
    }()

    private(set) lazy var collectionView: UICollectionView = {
        let layout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            guard let self, self.activeSections.indices.contains(index) else { return nil }
            let sectionID = self.activeSections[index]
            #if targetEnvironment(macCatalyst)
                let sideInset = SearchReadingColumn.horizontalInset(in: environment.container.effectiveContentSize.width)
            #else
                let sideInset: CGFloat = 16
            #endif
            if sectionID == .controls {
                let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(self.controlsHeight))
                let item = NSCollectionLayoutItem(layoutSize: size)
                let section = NSCollectionLayoutSection(group: .vertical(layoutSize: size, subitems: [item]))
                #if targetEnvironment(macCatalyst)
                    section.contentInsets = .init(top: 0, leading: sideInset, bottom: 0, trailing: sideInset)
                #endif
                return section
            }
            // Keep 16 pt of scrollable space after the last row, in addition to bar insets.
            let section = DiscoverCollectionView.gridSection(in: environment, bottomInset: 16, sideInset: sideInset)
            section.boundarySupplementaryItems = [NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .estimated(30)),
                elementKind: UICollectionView.elementKindSectionHeader,
                alignment: .top,
            )]
            return section
        }
        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .systemBackground
        collectionView.contentInsetAdjustmentBehavior = .always
        collectionView.keyboardDismissMode = .interactive
        collectionView.alwaysBounceVertical = true
        collectionView.allowsFocus = true
        collectionView.accessibilityIdentifier = "search.discover"
        collectionView.delegate = self
        return collectionView
    }()

    init(controls: UIView? = nil) {
        self.controls = controls
        activeSections = controls != nil ? [.controls, .trending, .popularUsers] : [.trending, .popularUsers]
        super.init()
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections(activeSections)
        if controls != nil {
            snapshot.appendItems([.controls], toSection: .controls)
        }
        snapshot.appendItems([.status(.trending)], toSection: .trending)
        snapshot.appendItems([.status(.popularUsers)], toSection: .popularUsers)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    func setControlsHeight(_ height: CGFloat) {
        guard controls != nil, controlsHeight != height else { return }
        controlsHeight = height
        collectionView.collectionViewLayout.invalidateLayout()
    }

    func reset() {
        source = nil
        generation = UUID()
        trendingSubscription = nil
        topics = [:]
        users = [:]
        loadingTopics = true
        loadingUsers = true
        updateSections([.trending: [], .popularUsers: []])
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: false)
    }

    func refresh(source: Source?) {
        guard let source else { return }
        self.source = nil
        generation = UUID()
        trendingSubscription = nil
        loadingTopics = true
        loadingUsers = true
        loadIfNeeded(source: source)
    }

    func loadIfNeeded(source: Source?) {
        guard let source, self.source !== source else { return }
        self.source = source
        let generation = self.generation

        // Both calls use the same data APIs as the standalone Discover destinations.
        source.trending.populateTrending()
        trendingSubscription = source.trending.$dataSource.combineLatest(source.trending.$updating)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak source] topics, updating in
                guard let self, let source, source === Account.shared.source, self.generation == generation else { return }
                self.loadingTopics = updating
                self.topics = [:]
                let items = topics.compactMap { topic -> Item? in
                    guard self.topics[topic.tag] == nil else { return nil }
                    self.topics[topic.tag] = topic
                    return .topic(topic.tag)
                }
                self.updateSections([.trending: items])
            }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let users = source.req.requestForUsers(limit: 50).filter { profile in
                !source.isTextMuted(text: profile.username)
                    && !source.isTextMuted(text: profile.name)
                    && !source.isTextMuted(text: profile.description)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, source === Account.shared.source, self.generation == generation else { return }
                self.loadingUsers = false
                self.users = [:]
                let items = users.compactMap { user -> Item? in
                    guard self.users[user.userId] == nil else { return nil }
                    self.users[user.userId] = user
                    return .user(user.userId)
                }
                self.updateSections([.popularUsers: items])
            }
        }
    }

    private func updateSections(_ sections: [Section: [Item]]) {
        var snapshot = dataSource.snapshot()
        var updated: [Item] = []
        for (section, content) in sections {
            let items = content.isEmpty ? [.status(section)] : content
            let previous = Set(snapshot.itemIdentifiers(inSection: section))
            snapshot.deleteItems(Array(previous))
            snapshot.appendItems(items, toSection: section)
            updated += items.filter { previous.contains($0) }
        }
        // Refresh retained browse cells in place. Never reconfigure the focused controls cell.
        snapshot.reconfigureItems(updated)
        dataSource.apply(snapshot, animatingDifferences: false) { [weak self] in self?.onUpdate?() }
    }

    private func makeCell(in collectionView: UICollectionView, at indexPath: IndexPath, for item: Item) -> UICollectionViewCell? {
        let cell: DiscoverCollectionCell
        switch item {
        case .controls:
            guard let controls else { return nil }
            return collectionView.dequeueConfiguredReusableCell(using: controlsRegistration, for: indexPath, item: controls)
        case let .topic(tag):
            guard let topic = topics[tag] else { return nil }
            cell = collectionView.dequeueConfiguredReusableCell(using: topicRegistration, for: indexPath, item: topic)
        case let .user(id):
            guard let user = users[id] else { return nil }
            cell = collectionView.dequeueConfiguredReusableCell(using: userRegistration, for: indexPath, item: user)
        case let .status(section):
            let cell = collectionView.dequeueConfiguredReusableCell(using: statusRegistration, for: indexPath, item: section)
            cell.setLoading(section == .trending ? loadingTopics : loadingUsers, label: section.title)
            return cell
        }
        cell.onSelect = { [weak self] in self?.select(item) }
        return cell
    }

    private func select(_ item: Item) {
        guard let (tag, id) = item.destination else { return }
        onSelect?(tag, id)
    }
}

extension SearchDiscoverLanding: UICollectionViewDelegate {
    func collectionView(_: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        dataSource.itemIdentifier(for: indexPath)?.destination != nil
    }

    func collectionView(_: UICollectionView, canFocusItemAt indexPath: IndexPath) -> Bool {
        dataSource.itemIdentifier(for: indexPath)?.destination != nil
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        let item = dataSource.itemIdentifier(for: indexPath)
        collectionView.deselectItem(at: indexPath, animated: true)
        if let item { select(item) }
    }
}

private extension SearchDiscoverLanding {
    final class ControlsCell: UICollectionViewCell {
        func host(_ controls: UIView) {
            guard controls.superview !== contentView else { return }
            controls.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(controls)
            #if targetEnvironment(macCatalyst)
                let leading = controls.leadingAnchor.constraint(equalTo: contentView.leadingAnchor)
                let trailing = controls.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
            #else
                let column = SearchReadingColumn.addGuide(to: contentView)
                let leading = controls.leadingAnchor.constraint(equalTo: column.leadingAnchor)
                let trailing = controls.trailingAnchor.constraint(equalTo: column.trailingAnchor)
            #endif
            NSLayoutConstraint.activate([
                controls.topAnchor.constraint(equalTo: contentView.topAnchor),
                controls.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
                leading,
                trailing,
            ])
        }
    }

    final class Header: UICollectionReusableView {
        let label = UILabel()

        override init(frame: CGRect) {
            super.init(frame: frame)
            label.font = .preferredFont(forTextStyle: .caption1)
            label.textColor = .secondaryLabel
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
            label.accessibilityTraits.insert(.header)
            addSubview(label)
            label.snp.makeConstraints { $0.edges.equalToSuperview() }
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }
    }

    final class StatusCell: UICollectionViewCell {
        let label = UILabel()
        private let spinner = UIActivityIndicatorView(style: .medium)

        override init(frame: CGRect) {
            super.init(frame: frame)
            label.font = .preferredFont(forTextStyle: .subheadline)
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
            label.textColor = .secondaryLabel
            let status = UIStackView(arrangedSubviews: [spinner, label])
            status.axis = .vertical
            status.alignment = .leading
            contentView.addSubview(status)
            status.snp.makeConstraints { $0.edges.equalToSuperview().inset(8) }
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        func setLoading(_ loading: Bool, label sectionTitle: String) {
            label.isHidden = loading
            spinner.accessibilityLabel = sectionTitle
            if loading { spinner.startAnimating() } else { spinner.stopAnimating() }
        }
    }
}
