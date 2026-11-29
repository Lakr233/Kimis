import Foundation

public extension TimelineSource {
    func requestUpdate(direction: FetchDirection) {
        enqueueUpdate(direction: direction, intent: .explicit)
    }

    /// Refresh the newest posts. Completion runs on main, including when the
    /// request is rejected or cancelled. A non-nil order must still be rendered
    /// by the caller; nil means this request produced no timeline patch.
    func requestRefresh(completion: @escaping @MainActor (Int?) -> Void) {
        enqueueUpdate(direction: .newer, intent: .explicit, refreshCompletion: completion)
    }

    /// Page only from the snapshot committed by the visible feed.
    func requestOlderPage(throughPatch: Int, whileActive: @escaping @MainActor () -> Bool) {
        enqueueUpdate(direction: .older, intent: .explicit, throughPatch: throughPatch, shouldStart: whileActive)
    }

    /// The empty feed cannot generate a tail-scroll hint. Offer one page per tap.
    func requestOlderPageFromEmptyFeed(throughPatch: Int, whileActive: @escaping @MainActor () -> Bool) {
        enqueueUpdate(direction: .older, intent: .explicit, throughPatch: throughPatch, userInitiated: true, shouldStart: whileActive)
    }

    func canLoadOlderFromEmptyFeed(throughPatch: Int) -> Bool {
        transactionQueue.sync {
            dataSource.rows.isEmpty && tailCursor(throughPatch: throughPatch, userInitiated: true) != nil
        }
    }

    func requestInitialUpdateIfNeeded() {
        enqueueUpdate(direction: .newer, intent: .initial)
    }

    /// Warm a cold feed without selecting it or refreshing a usable cache.
    func requestWarmupIfNeeded() {
        enqueueUpdate(direction: .newer, intent: .warmup)
    }

    /// An approach is disposable until the reader is still near this gap at request time.
    /// Completion carries the splice order so the caller can wait for the new cursor to render.
    func requestGapFill(
        id: UUID,
        whileActive: @escaping @MainActor () -> Bool,
        completion: @escaping @MainActor (Int?) -> Void,
    ) {
        DispatchQueue.global().async {
            self.fetcherSenderLock.lock()
            defer { self.fetcherSenderLock.unlock() }
            guard self.ctx?.availableTimelineEndpoints.contains(self.endpoint) == true,
                  !self.fetcherQueue.operations.contains(where: { ($0 as? Fetcher)?.gapID != nil && !$0.isFinished }) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            self.fetcherQueue.addOperation(Fetcher(
                timelineSource: self, direction: .older, gapID: id, shouldStart: whileActive, gapCompletion: completion,
            ))
        }
    }

    private enum UpdateIntent {
        case explicit, initial, warmup
    }

    private func enqueueUpdate(
        direction: FetchDirection,
        intent: UpdateIntent,
        throughPatch: Int? = nil,
        userInitiated: Bool = false,
        shouldStart: (@MainActor () -> Bool)? = nil,
        refreshCompletion: (@MainActor (Int?) -> Void)? = nil,
    ) {
        guard !Thread.isMainThread else {
            DispatchQueue.global().async {
                self.enqueueUpdate(
                    direction: direction, intent: intent, throughPatch: throughPatch, userInitiated: userInitiated,
                    shouldStart: shouldStart, refreshCompletion: refreshCompletion,
                )
            }
            return
        }

        if direction == .older {
            // Scroll hints are disposable, not work to queue behind a refresh.
            guard fetcherSenderLock.try() else { return }
        } else {
            fetcherSenderLock.lock()
        }
        defer { fetcherSenderLock.unlock() }
        guard ctx?.availableTimelineEndpoints.contains(endpoint) == true else {
            if let refreshCompletion { DispatchQueue.main.async { refreshCompletion(nil) } }
            return
        }
        if intent == .explicit, direction == .newer {
            // Supersede background/tail work, but don't throw away a reader's gap fill.
            for case let fetcher as Fetcher in fetcherQueue.operations where fetcher.gapID == nil {
                fetcher.cancel()
            }
        } else {
            guard fetcherQueue.operationCount == 0 else { return }
            if intent != .explicit, hasRequestedInitialUpdate { return }
            if intent == .warmup, !obtainDataSource().rows.isEmpty { return }
        }
        if direction == .newer { hasRequestedInitialUpdate = true }
        fetcherQueue.addOperation(Fetcher(
            timelineSource: self, direction: direction, throughPatch: throughPatch, userInitiated: userInitiated,
            shouldStart: shouldStart, refreshCompletion: refreshCompletion,
        ))
    }
}

extension TimelineSource {
    final class Fetcher: Operation, @unchecked Sendable {
        weak var timelineSource: TimelineSource?
        let direction: FetchDirection
        let gapID: UUID?
        private var gapSpliceOrder: Int?
        private let throughPatch: Int?
        private let userInitiated: Bool
        private let shouldStart: (@MainActor () -> Bool)?
        private let gapCompletion: (@MainActor (Int?) -> Void)?
        private let refreshReceipt: RefreshReceipt?

        private final class RefreshReceipt: @unchecked Sendable {
            // Written only in main(), then read once after the operation finishes.
            var patchOrder: Int?
        }

        init(
            timelineSource: TimelineSource,
            direction: FetchDirection,
            gapID: UUID? = nil,
            throughPatch: Int? = nil,
            userInitiated: Bool = false,
            shouldStart: (@MainActor () -> Bool)? = nil,
            gapCompletion: (@MainActor (Int?) -> Void)? = nil,
            refreshCompletion: (@MainActor (Int?) -> Void)? = nil,
        ) {
            self.timelineSource = timelineSource
            self.direction = direction
            self.gapID = gapID
            self.throughPatch = throughPatch
            self.userInitiated = userInitiated
            self.shouldStart = shouldStart
            self.gapCompletion = gapCompletion
            let receipt = refreshCompletion.map { _ in RefreshReceipt() }
            refreshReceipt = receipt
            super.init()
            if let refreshCompletion, let receipt {
                // Operation can skip main() when cancelled while still enqueued.
                completionBlock = {
                    let order = receipt.patchOrder
                    DispatchQueue.main.async { refreshCompletion(order) }
                }
            }
        }

        override func main() {
            defer {
                if let gapCompletion {
                    let order = gapSpliceOrder
                    DispatchQueue.main.async { gapCompletion(order) }
                }
            }
            guard !isCancelled, let timeline = timelineSource, let ctx = timeline.ctx,
                  ctx.availableTimelineEndpoints.contains(timeline.endpoint) else { return }
            let (coverage, snapshot, localPosts, lineage, tailCursor) = timeline.transactionQueue.sync {
                (timeline.coverage, timeline.dataSource, Set(timeline.confirmedPosts.values.map(\.presentationID)), timeline.tailLineage,
                 direction == .older && gapID == nil
                     ? timeline.tailCursor(throughPatch: throughPatch, userInitiated: userInitiated) : nil)
            }
            let represented = Set(snapshot.rows.flatMap { row -> [NoteID] in
                if case let .note(node) = row, !localPosts.contains(node.presentationID) { return node.representedNotes() }
                return []
            })

            if let gapID {
                guard let index = coverage.gapIDs.firstIndex(of: gapID), snapshot.rows.contains(where: {
                    if case let .gap(gap) = $0 { return gap.id == gapID && gap.state.canRequest }
                    return false
                }) else { return }
                fillGap(gapID, at: index, coverage: coverage, represented: represented, timeline: timeline, ctx: ctx)
                return
            }

            if direction == .older {
                guard let tailCursor else { return }
                // The reader can switch feeds before a disposable scroll hint starts.
                if let shouldStart, !DispatchQueue.main.sync(execute: { shouldStart() }) { return }
                guard !isCancelled else { return }
                timeline.updating = true
                defer { timeline.updating = false }
                let outcome = pageTail(from: tailCursor, lineage: lineage, represented: represented, timeline: timeline, ctx: ctx)
                if snapshot.rows.isEmpty, !isCancelled { timeline.publishLatestFetchState(outcome) }
            } else {
                timeline.updating = true
                defer { timeline.updating = false }
                timeline.publishLatestFetchState(.loading)
                let outcome = refresh(toward: coverage.segments.first ?? [], represented: represented, timeline: timeline, ctx: ctx)
                // Even if superseded just after committing, wait for the patch
                // this operation actually published, not the next fetch's state.
                if case let .content(order) = outcome { refreshReceipt?.patchOrder = order }
                if !isCancelled { timeline.publishLatestFetchState(outcome) }
            }
        }

        private func pageTail(from cursor: NoteID, lineage: Int, represented: Set<NoteID>, timeline: TimelineSource, ctx: Source) -> LatestFetchState {
            let page = OlderPaging.scan(from: cursor, userInitiated: userInitiated, isCancelled: { self.isCancelled }) { cursor in
                self.requestPage(untilId: cursor, timeline: timeline, ctx: ctx, reportErrors: true)
            } resolve: { ids in
                let candidates = ids.filter { !represented.contains($0) }
                self.requestExtraNoteInfo(with: candidates, ctx: ctx)
                return self.resolve(candidates, timeline: timeline, ctx: ctx)
            }
            guard !isCancelled else { return .failed }
            var patchOrder: Int?
            timeline.beginTransaction { order in
                guard !self.isCancelled else { return }
                timeline.olderPaging.record(page.outcome, cursor: cursor, lineage: lineage, now: ProcessInfo.processInfo.systemUptime)
                if !page.ids.isEmpty {
                    timeline.coverage.append(page.ids)
                    timeline.saveContiguousCache()
                }
                if timeline.appendFetchedPatch(kind: .append, order: order, rows: page.items, rawIDs: page.ids) {
                    patchOrder = order
                }
            }
            if let patchOrder { return .content(throughPatch: patchOrder) }
            return page.outcome == .failed ? .failed : .noVisibleNotes
        }

        private func refresh(toward top: [NoteID], represented: Set<NoteID>, timeline: TimelineSource, ctx: Source) -> LatestFetchState {
            let outcome = CatchUp.run(toward: top, isCancelled: { self.isCancelled }) { cursor in
                self.requestPage(untilId: cursor, timeline: timeline, ctx: ctx, reportErrors: cursor == nil)
            }
            guard !isCancelled else { return .failed }
            guard !outcome.ids.isEmpty else {
                switch outcome.stop {
                case .empty: return .empty
                case .connected: return .noVisibleNotes
                default: return .failed
                }
            }

            var rows = resolve(outcome.ids.filter { !represented.contains($0) }, timeline: timeline, ctx: ctx)
            var newGap: UUID?
            if !top.isEmpty, let state = outcome.gapState {
                let id = UUID()
                newGap = id
                rows.append(.gap(.init(id: id, state: state)))
            }

            var patchOrder: Int?
            timeline.beginTransaction { order in
                guard !self.isCancelled else { return }
                timeline.coverage.prepend(outcome.ids, gapID: newGap)
                timeline.saveContiguousCache()
                if timeline.appendFetchedPatch(kind: .insert, order: order, rows: rows, rawIDs: outcome.ids) {
                    patchOrder = order
                }
            }
            return patchOrder.map { .content(throughPatch: $0) } ?? .noVisibleNotes
        }

        private func fillGap(_ id: UUID, at index: Int, coverage: Coverage, represented: Set<NoteID>, timeline: TimelineSource, ctx: Source) {
            var pending = false
            let outcome = CatchUp.run(
                untilId: coverage.segments[index].last,
                toward: coverage.segments[index + 1],
                isCancelled: { self.isCancelled },
                shouldRequest: {
                    // An in-flight synchronous request may finish, but don't start
                    // another page once the reader leaves this gap or the feed.
                    guard ctx.availableTimelineEndpoints.contains(timeline.endpoint) else { return false }
                    return DispatchQueue.main.sync {
                        guard self.shouldStart?() == true else { return false }
                        if !pending { timeline.pendingGapID = id }
                        return true
                    }
                },
            ) { cursor in
                pending = true
                return self.requestPage(untilId: cursor, timeline: timeline, ctx: ctx, reportErrors: false)
            }
            if pending { DispatchQueue.main.sync { timeline.pendingGapID = nil } }
            guard pending, !isCancelled else { return }
            let connected = outcome.stop == .connected
            let accepted = outcome.ids
            var rows = resolve(accepted.filter { !represented.contains($0) }, timeline: timeline, ctx: ctx)
            if let state = outcome.gapState {
                rows.append(.gap(.init(id: id, state: state)))
            }
            timeline.beginTransaction { order in
                timeline.coverage.fill(at: index, with: accepted, connected: connected)
                timeline.saveContiguousCache()
                _ = timeline.appendFetchedPatch(kind: .splice(gapID: id), order: order, rows: rows, rawIDs: accepted)
                self.gapSpliceOrder = order
            }
        }

        private func requestPage(untilId: NoteID?, timeline: TimelineSource, ctx: Source, reportErrors: Bool) -> [NoteID?]? {
            let page = ctx.req.requestTimelinePage(endpoint: timeline.endpoint.rawValue, untilId: untilId, reportErrors: reportErrors)
            if timeline.endpoint != .home, !isCancelled {
                timeline.transactionQueue.sync(execute: DispatchWorkItem(flags: .barrier) { timeline.hasSuccessfulFeedRead = page != nil })
            }
            return page
        }

        private func resolve(_ ids: [NoteID], timeline: TimelineSource, ctx: Source) -> [Row] {
            guard !ids.isEmpty else { return [] }
            let storedIDs = ids.filter { ctx.notes.retain($0) != nil }
            let resolver = NoteTreeResolver(requirements: storedIDs, storage: ctx.notes)
            return timeline.filteringMuted(nodes: resolver.resolve()).map(Row.note)
        }

        private func requestExtraNoteInfo(with items: [NoteID], ctx: Source) {
            let sem = DispatchSemaphore(value: 5)
            let group = DispatchGroup()
            for nid in items {
                sem.wait()
                group.enter()
                DispatchQueue.global().async {
                    defer {
                        sem.signal()
                        group.leave()
                    }
                    guard !self.isCancelled else { return }
                    self.requestExtraNoteInfoForReply(withNoteId: nid, ctx: ctx)
                }
            }
            group.wait()
        }

        private func requestExtraNoteInfoForReply(withNoteId noteId: NoteID, ctx: Source, searchDepth: Int = 0) {
            /*

             拉取额外数据 流程说明 对应处理三种嘟文 note, renote, reply

             > note
             此类数据会被标记为 “需要展示”
             此类数据不需要拉取更多信息 直接处理

             > renote
             此类数据会被标记为 “需要展示”
             同时需要拉取更多的信息

             > reply
             此类数据并不会被标记为需要展示，需要额外解析一些数据
             会开始从当前节点开始往上找头 并将整颗树设置为需要展示
             如果不能在本地找到嘟文的头 或者网络请求总层数超过三层 则添加一个加载更多的头

             不论哪一种拉取 对本地展示的数据均不更新 稍后交由视图层触发更新
             eg: 页面停留超过 3 秒 发起更新请求

             */

            assert(!Thread.isMainThread)

            // 先拿到数据
            var note: Note?
            if let retainNote = ctx.notes.retain(noteId) {
                note = retainNote
            } else { // request to get
                if let rawNote = ctx.network.requestForNote(with: noteId) {
                    print("[*] requesting extra note remote info with id \(noteId)")
                    ctx.spider.spidering(rawNote)
                }
                if let retainNote = ctx.notes.retain(noteId) {
                    note = retainNote
                }
            }
            guard let note else {
                print("[E] unable to retain a note with id \(noteId)")
                return
            }

            // 仅处理回复的消息 并且没有超出拉取限制
            if let inReplyTo = note.replyId, searchDepth < 3 {
                // 递归下载新数据
                requestExtraNoteInfoForReply(withNoteId: inReplyTo, ctx: ctx, searchDepth: searchDepth + 1)
            }
            if let inRenoteTo = note.renoteId, searchDepth < 3 {
                // 递归下载新数据 renote 只下载一条
                requestExtraNoteInfoForReply(withNoteId: inRenoteTo, ctx: ctx, searchDepth: searchDepth + 100_000)
            }
        }
    }
}
