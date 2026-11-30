//
//  BookmarkSource.swift
//
//
//  Created by Lakr Aream on 2022/11/30.
//

import Foundation
import Network

private let kMaxBookmarkCount = 1024

public class BookmarkSource: ObservableObject {
    weak var ctx: Source?

    @Published public private(set) var updating: Bool = false
    @Published public private(set) var dataSource = [NoteID]() {
        didSet {
            print("[*] book mark updated \(dataSource.count) notes")
            ctx?.properties.setProperty(toKey: .bookmark, withObject: dataSource)
        }
    }

    var throttle = Date(timeIntervalSince1970: 0)
    private var nextUntilId: String?

    private var ticket: UUID? {
        didSet { updating = ticket != nil }
    }

    init(context: Source) {
        ctx = context
        dataSource = context.properties.readProperty(
            fromKey: .bookmark,
            defaultValue: [NoteID](),
        )
        if dataSource.count > kMaxBookmarkCount {
            dataSource.removeLast(dataSource.count - kMaxBookmarkCount)
        }
    }

    public func fetchMoreBookmark() {
        fetchBookmark(reload: false, force: false)
    }

    public func reloadBookmark(force: Bool = false) {
        fetchBookmark(reload: true, force: force)
    }

    private func fetchBookmark(reload: Bool, force: Bool) {
        guard ticket == nil, throttle.timeIntervalSinceNow < 0 || force else { return }
        let ticket = UUID()
        self.ticket = ticket
        // Cached note IDs cannot seed a favorite cursor. Start at the head until we have a wire cursor.
        let untilId = reload ? nil : nextUntilId
        let orig = untilId == nil ? [] : dataSource
        DispatchQueue.global().async {
            var throttleNext: TimeInterval = 2
            defer {
                self.throttle = Date() + throttleNext
                self.ticket = nil
            }

            guard let page = self.ctx?.req.requestForUserFavorites(untilId: untilId),
                  self.ticket == ticket
            else { return }

            if !reload, page.nextUntilId == nil { throttleNext = 10 }
            if untilId == nil || page.nextUntilId != nil { self.nextUntilId = page.nextUntilId }

            var deduplicate = Set<NoteID>(orig)
            let updated = orig + page.notes.filter { deduplicate.insert($0).inserted }
            if updated != self.dataSource { self.dataSource = updated }
        }
    }
}
