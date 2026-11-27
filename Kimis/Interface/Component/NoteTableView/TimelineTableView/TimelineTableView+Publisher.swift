//
//  TimelineTableView+Publisher.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/12/7.
//

import Combine
import Foundation

extension TimelineTableView {
    func createPublishers() {
        Publishers.CombineLatest3(
            timeline.updateAvailable,
            $layoutWidth
                .filter { $0 > 0 }
                .removeDuplicates(),
            refreshCaller,
        )
        .debounce(for: .seconds(0.1), scheduler: _dataBuildQueue)
        .receive(on: _dataBuildQueue)
        .sink { [weak self] _ in
            self?.preparePatchesIfNeededAndRenderUpdate()
        }
        .store(in: &cancellable)

        timeline.$updating
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in self?.setFetchProgress(value) }
            .store(in: &cancellable)

        $scrollLocation
            .debounce(for: .seconds(0.1), scheduler: RunLoop.main)
            .filter { $0.y > 100 }
            .compactMap { [weak self] _ in
                guard let self, isActive else { return nil as IndexPath? }
                return indexPathsForVisibleRows?.middle
            }
            .compactMap { [weak self] value in
                self?.retainContext(atIndexPath: value)
            }
            .compactMap(\.noteId)
            .removeDuplicates()
            .sink { [weak self] value in
                self?.timeline.pointOfInterest = value
            }
            .store(in: &cancellable)

        // Reading anchors scan the feed; keep that work out of every scroll frame.
        // Deactivation separately saves synchronously before switching feeds or layouts.
        $scrollLocation
            .dropFirst()
            .debounce(for: .seconds(0.12), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, isActive, window != nil else { return }
                rememberViewport()
            }
            .store(in: &cancellable)

        // Deferred because @Published sends before its new value has been stored and table rows may be reloading.
        $scrollLocation
            .throttle(for: .milliseconds(100), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in self?.updateGuiderCount() }
            .store(in: &cancellable)

        $scrollLocation
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.didScrollVertically() }
            .store(in: &cancellable)
    }
}
