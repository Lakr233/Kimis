//
//  TimelineFeedView+Publisher.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/12/7.
//

import Combine
import UIKit

extension TimelineFeedView {
    func createPublishers() {
        source?.notesChange
            .debounce(for: .seconds(0.1), scheduler: DispatchQueue.global())
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshCaller.send(true) }
            .store(in: &cancellable)

        Publishers.CombineLatest3(
            timeline.updateAvailable,
            $layoutWidth
                // Deduplicate before filtering so W → 0 → W emits W again.
                .removeDuplicates()
                .filter { $0 > 0 },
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

        timeline.$pendingGapID
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshGapSpinners() }
            .store(in: &cancellable)

        NotificationCenter.default.publisher(for: UIScene.didActivateNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshGapSpinners()
                self?.scheduleGapCheck()
            }
            .store(in: &cancellable)

        $scrollLocation
            .debounce(for: .seconds(0.1), scheduler: RunLoop.main)
            .filter { $0.y > 100 }
            .compactMap { [weak self] _ in
                guard let self, isActive else { return nil as Int? }
                return visibleRows.middle
            }
            .compactMap { [weak self] value in
                self?.context[safe: value]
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
