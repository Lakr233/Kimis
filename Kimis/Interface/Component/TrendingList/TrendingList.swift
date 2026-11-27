//
//  TrendingList.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/27.
//

import Combine
import ListViewKit
import Module
import Source
import UIKit

@MainActor
final class TrendingList {
    private enum Row: Hashable, Identifiable, Sendable {
        enum ID: Hashable {
            case topic(tag: String, occurrence: Int)
            case footer
        }

        case topic(tag: String, occurrence: Int, usersCount: Int)
        case footer(count: Int, updating: Bool)

        var id: ID {
            switch self {
            case let .topic(tag, occurrence, _): .topic(tag: tag, occurrence: occurrence)
            case .footer: .footer
            }
        }

        var isTopic: Bool {
            if case .topic = self { return true }
            return false
        }
    }

    private let listView = ListView<Row>()
    var scrollView: UIScrollView { listView }

    private var topics: [Row] = []
    private var updating = false
    private var cancellable = Set<AnyCancellable>()

    init(source: Source?) {
        listView.backgroundColor = .clear
        listView.rows {
            ListRow(TopicRow.self)
                .when { $0.isTopic }
                .height { _, _ in TopicRow.height }
                .estimatedHeight(TopicRow.height)
                .configure { [weak self] row, item, _ in
                    guard case let .topic(tag, _, usersCount) = item else { return }
                    row.load(tag: tag, usersCount: usersCount) { [weak self] in
                        guard let self else { return }
                        ControllerRouting.pushing(tag: .hashtag, referencer: self.scrollView, associatedData: tag)
                    }
                }
            ListRow(FooterRow.self)
                .height { _, _ in FooterRow.height }
                .estimatedHeight(FooterRow.height)
                .configure { row, item, _ in
                    guard case let .footer(count, updating) = item else { return }
                    row.load(count: count, updating: updating)
                }
        }
        render()

        source?.trending.$dataSource
            .debounce(for: .seconds(0.1), scheduler: DispatchQueue.global())
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in self?.updateTopics(value) }
            .store(in: &cancellable)

        source?.trending.$updating
            .debounce(for: .seconds(0.1), scheduler: DispatchQueue.global())
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                guard let self else { return }
                updating = value
                render()
            }
            .store(in: &cancellable)
    }

    private func updateTopics(_ value: [Trending]) {
        // Counts can change without changing identity. Keep duplicate tags, but give
        // each occurrence a distinct ID so the list can diff them safely.
        var occurrences: [String: Int] = [:]
        topics = value.map { topic in
            let occurrence = occurrences[topic.tag, default: 0]
            occurrences[topic.tag] = occurrence + 1
            return .topic(tag: topic.tag, occurrence: occurrence, usersCount: topic.usersCount)
        }
        render()
    }

    private func render() {
        listView.apply(topics + [.footer(count: topics.count, updating: updating)], animated: false)
    }
}
