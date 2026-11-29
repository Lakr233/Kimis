import Combine
import Module
import Source
import UIKit

final class DiscoverSearchController: SearchController {
    init(serviceForSource: @escaping (Source) -> SearchResultsService = SearchResultsService.init(source:)) {
        super.init(showsBookmarks: true, serviceForSource: serviceForSource)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }
}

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

    private let controls: UIView
    private var controlsHeight: CGFloat = 56
    var onSelect: ((ControllerRouting.RoutingTag, String) -> Void)?
    var onUpdate: (() -> Void)?

    private weak var source: Source?
    private var generation = UUID()
    private var trendingSubscription: AnyCancellable?
    private var topics: [Trending] = []
    private var users: [UserProfile] = []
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
    private let headerRegistration = UICollectionView.SupplementaryRegistration<Header>(elementKind: UICollectionView.elementKindSectionHeader) { header, _, indexPath in
        header.label.text = Section.allCases[indexPath.section].title
    }

    private(set) lazy var collectionView: UICollectionView = {
        let layout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            guard let self else { return nil }
            if Section.allCases[index] == .controls {
                let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(self.controlsHeight))
                let item = NSCollectionLayoutItem(layoutSize: size)
                return NSCollectionLayoutSection(group: .vertical(layoutSize: size, subitems: [item]))
            }
            let section = DiscoverCollectionView.gridSection(in: environment, bottomInset: 16)
            section.boundarySupplementaryItems = [NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .estimated(30)),
                elementKind: UICollectionView.elementKindSectionHeader,
                alignment: .top,
            )]
            return section
        }
        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .systemBackground
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.keyboardDismissMode = .interactive
        collectionView.alwaysBounceVertical = true
        collectionView.allowsFocus = true
        collectionView.accessibilityIdentifier = "search.discover"
        collectionView.dataSource = self
        collectionView.delegate = self
        return collectionView
    }()

    init(controls: UIView) {
        self.controls = controls
        super.init()
    }

    func setControlsHeight(_ height: CGFloat) {
        guard controlsHeight != height else { return }
        controlsHeight = height
        collectionView.collectionViewLayout.invalidateLayout()
    }

    func reset() {
        source = nil
        generation = UUID()
        trendingSubscription = nil
        updateSections([Section.trending.rawValue, Section.popularUsers.rawValue]) {
            self.topics = []
            self.users = []
            self.loadingTopics = true
            self.loadingUsers = true
        }
        collectionView.setContentOffset(.zero, animated: false)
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
                self.updateSections([Section.trending.rawValue]) {
                    self.topics = topics
                    self.loadingTopics = updating
                }
            }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let users = source.req.requestForUsers(limit: 50).filter { profile in
                !source.isTextMuted(text: profile.username)
                    && !source.isTextMuted(text: profile.name)
                    && !source.isTextMuted(text: profile.description)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, source === Account.shared.source, self.generation == generation else { return }
                self.updateSections([Section.popularUsers.rawValue]) {
                    self.users = users
                    self.loadingUsers = false
                }
            }
        }
    }

    private func updateSections(_ indexes: IndexSet, changes: @escaping () -> Void) {
        // Only update browse data. Reloading the collection would recycle a focused search field.
        UIView.performWithoutAnimation {
            collectionView.performBatchUpdates {
                changes()
                self.collectionView.reloadSections(indexes)
            }
        }
        onUpdate?()
    }
}

extension SearchDiscoverLanding: UICollectionViewDataSource, UICollectionViewDelegate {
    func numberOfSections(in _: UICollectionView) -> Int { Section.allCases.count }

    func collectionView(_: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        switch Section.allCases[section] {
        case .controls: 1
        case .trending: max(1, topics.count)
        case .popularUsers: max(1, users.count)
        }
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let section = Section.allCases[indexPath.section]
        switch section {
        case .controls:
            return collectionView.dequeueConfiguredReusableCell(using: controlsRegistration, for: indexPath, item: controls)
        case .trending where !topics.isEmpty:
            let topic = topics[indexPath.item]
            let cell = collectionView.dequeueConfiguredReusableCell(using: topicRegistration, for: indexPath, item: topic)
            cell.onSelect = { [weak self] in self?.onSelect?(.hashtag, topic.tag) }
            return cell
        case .popularUsers where !users.isEmpty:
            let user = users[indexPath.item]
            let cell = collectionView.dequeueConfiguredReusableCell(using: userRegistration, for: indexPath, item: user)
            cell.onSelect = { [weak self] in self?.onSelect?(.user, user.userId) }
            return cell
        default:
            let cell = collectionView.dequeueConfiguredReusableCell(using: statusRegistration, for: indexPath, item: section)
            cell.setLoading(section == .trending ? loadingTopics : loadingUsers, label: section.title)
            return cell
        }
    }

    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind _: String, at indexPath: IndexPath) -> UICollectionReusableView {
        collectionView.dequeueConfiguredReusableSupplementary(using: headerRegistration, for: indexPath)
    }

    func collectionView(_: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        isContentItem(at: indexPath)
    }

    func collectionView(_: UICollectionView, canFocusItemAt indexPath: IndexPath) -> Bool {
        isContentItem(at: indexPath)
    }

    private func isContentItem(at indexPath: IndexPath) -> Bool {
        switch Section.allCases[indexPath.section] {
        case .controls: false
        case .trending: topics.indices.contains(indexPath.item)
        case .popularUsers: users.indices.contains(indexPath.item)
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        (collectionView.cellForItem(at: indexPath) as? DiscoverCollectionCell)?.onSelect?()
    }
}

private extension SearchDiscoverLanding {
    final class ControlsCell: UICollectionViewCell {
        func host(_ controls: UIView) {
            guard controls.superview !== contentView else { return }
            controls.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(controls)
            NSLayoutConstraint.activate([
                controls.topAnchor.constraint(equalTo: contentView.topAnchor),
                controls.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
                controls.leadingAnchor.constraint(equalTo: contentView.readableContentGuide.leadingAnchor, constant: 8),
                controls.trailingAnchor.constraint(equalTo: contentView.readableContentGuide.trailingAnchor, constant: -8),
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
