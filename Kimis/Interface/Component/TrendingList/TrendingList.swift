//
//  TrendingList.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/27.
//

import Combine
import Module
import Source
import UIKit

@MainActor
final class TrendingList: NSObject, UICollectionViewDelegate {
    private struct TopicID: Hashable {
        let tag: String
        let occurrence: Int
    }

    private enum Section { case topics }

    private let collectionView = DiscoverCollectionView()
    var scrollView: UIScrollView { collectionView }

    private var counts: [TopicID: Int] = [:]
    private var cancellable = Set<AnyCancellable>()
    private lazy var dataSource = makeDataSource()

    init(source: Source?) {
        super.init()
        collectionView.delegate = self
        updateTopics([])

        source?.trending.$dataSource
            .debounce(for: .seconds(0.1), scheduler: DispatchQueue.global())
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in self?.updateTopics(value) }
            .store(in: &cancellable)

        source?.trending.$updating
            .debounce(for: .seconds(0.1), scheduler: DispatchQueue.global())
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in self?.collectionView.isUpdating = value }
            .store(in: &cancellable)
    }

    private func makeDataSource() -> UICollectionViewDiffableDataSource<Section, TopicID> {
        let registration = UICollectionView.CellRegistration<TopicCell, TopicID> { [weak self] cell, _, id in
            guard let self else { return }
            cell.configure(tag: id.tag, usersCount: counts[id, default: 0])
            cell.onSelect = { [weak self] in
                guard let self else { return }
                ControllerRouting.pushing(tag: .hashtag, referencer: scrollView, associatedData: id.tag)
            }
        }
        let dataSource = UICollectionViewDiffableDataSource<Section, TopicID>(collectionView: collectionView) { view, indexPath, id in
            view.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: id)
        }
        dataSource.supplementaryViewProvider = { [weak self] _, _, indexPath in
            self?.collectionView.footer(at: indexPath)
        }
        return dataSource
    }

    private func updateTopics(_ topics: [Trending]) {
        // Keep duplicate tags distinct, while counts can change without changing identity.
        var occurrences: [String: Int] = [:]
        var nextCounts: [TopicID: Int] = [:]
        let ids = topics.map { topic in
            let occurrence = occurrences[topic.tag, default: 0]
            occurrences[topic.tag] = occurrence + 1
            let id = TopicID(tag: topic.tag, occurrence: occurrence)
            nextCounts[id] = topic.usersCount
            return id
        }
        let previousCounts = counts
        counts = nextCounts
        collectionView.footerText = topics.isEmpty
            ? NSLocalizedString("No Trending Hashtags", comment: "Empty state footer when there are no trending hashtags")
            : String.localizedStringWithFormat(NSLocalizedString("%lld trending hashtags", comment: "Pluralized footer count of trending hashtags"), Int64(topics.count))

        var snapshot = NSDiffableDataSourceSnapshot<Section, TopicID>()
        snapshot.appendSections([.topics])
        snapshot.appendItems(ids)
        snapshot.reconfigureItems(ids.filter { previousCounts[$0] != nil && previousCounts[$0] != nextCounts[$0] })
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        (collectionView.cellForItem(at: indexPath) as? TopicCell)?.onSelect?()
    }
}
