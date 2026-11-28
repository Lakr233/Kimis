import Foundation

public extension TimelineSource {
    func requestUpdate(direction: FetchDirection) {
        enqueueUpdate(direction: direction, intent: .explicit)
    }

    /// Page only from the snapshot committed by the visible feed.
    func requestOlderPage(throughPatch: Int, whileActive: @escaping @MainActor () -> Bool) {
        enqueueUpdate(direction: .older, intent: .explicit, throughPatch: throughPatch, shouldStart: whileActive)
    }

    func requestInitialUpdateIfNeeded() {
        enqueueUpdate(direction: .newer, intent: .initial)
    }

    /// Warm a cold feed without selecting it or refreshing a usable cache.
    func requestWarmupIfNeeded() {
        enqueueUpdate(direction: .newer, intent: .warmup)
    }

    func requestGapFill(id: UUID) {
        DispatchQueue.global().async {
            self.fetcherSenderLock.lock()
            defer { self.fetcherSenderLock.unlock() }
            guard self.ctx?.availableTimelineEndpoints.contains(self.endpoint) == true,
                  !self.fetcherQueue.operations.contains(where: { ($0 as? Fetcher)?.gapID == id && !$0.isFinished }) else { return }
            self.fetcherQueue.addOperation(Fetcher(timelineSource: self, direction: .older, gapID: id))
        }
    }

    private enum UpdateIntent {
        case explicit, initial, warmup
    }

    private func enqueueUpdate(
        direction: FetchDirection,
        intent: UpdateIntent,
        throughPatch: Int? = nil,
        shouldStart: (@MainActor () -> Bool)? = nil,
    ) {
        guard !Thread.isMainThread else {
            DispatchQueue.global().async {
                self.enqueueUpdate(direction: direction, intent: intent, throughPatch: throughPatch, shouldStart: shouldStart)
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
        guard ctx?.availableTimelineEndpoints.contains(endpoint) == true else { return }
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
            timelineSource: self, direction: direction, throughPatch: throughPatch, shouldStart: shouldStart,
        ))
    }
}

extension TimelineSource {
    final class Fetcher: Operation, @unchecked Sendable {
        weak var timelineSource: TimelineSource?
        let direction: FetchDirection
        let gapID: UUID?
        private let throughPatch: Int?
        private let shouldStart: (@MainActor () -> Bool)?

        init(
            timelineSource: TimelineSource,
            direction: FetchDirection,
            gapID: UUID? = nil,
            throughPatch: Int? = nil,
            shouldStart: (@MainActor () -> Bool)? = nil,
        ) {
            self.timelineSource = timelineSource
            self.direction = direction
            self.gapID = gapID
            self.throughPatch = throughPatch
            self.shouldStart = shouldStart
            super.init()
        }

        override func main() {
            guard !isCancelled, let timeline = timelineSource, let ctx = timeline.ctx,
                  ctx.availableTimelineEndpoints.contains(timeline.endpoint) else { return }
            let (coverage, snapshot, lineage, canPageTail) = timeline.transactionQueue.sync {
                let coverage = timeline.coverage
                let snapshot = timeline.dataSource
                let lineage = timeline.patches.last(where: { $0.kind == .replace })?.order ?? Int.min
                var canPageTail = false
                if gapID == nil, direction == .older, let cursor = coverage.segments.last?.last,
                   throughPatch == nil || throughPatch == snapshot.orderEqualAndBefore {
                    canPageTail = timeline.olderPaging.canRequest(
                        cursor: cursor, lineage: lineage, now: ProcessInfo.processInfo.systemUptime,
                    )
                }
                return (coverage, snapshot, lineage, canPageTail)
            }
            let represented = Set(snapshot.rows.flatMap { row -> [NoteID] in
                if case let .note(node) = row { return node.representedNotes() }
                return []
            })

            if let gapID {
                guard let index = coverage.gapIDs.firstIndex(of: gapID) else { return }
                fillGap(gapID, at: index, coverage: coverage, represented: represented, timeline: timeline, ctx: ctx)
                return
            }

            if direction == .older {
                guard canPageTail else { return }
                // The reader can switch feeds before a disposable scroll hint starts.
                if let shouldStart, !DispatchQueue.main.sync(execute: { shouldStart() }) { return }
                guard !isCancelled else { return }
            }

            timeline.updating = true
            defer { timeline.updating = false }
            if direction == .newer { timeline.publishLatestFetchState(.loading) }
            let outcome = update(coverage: coverage, represented: represented, timeline: timeline, ctx: ctx)
            guard !isCancelled else { return }
            if direction == .newer {
                timeline.publishLatestFetchState(outcome)
            } else if let tail = coverage.segments.last?.last {
                timeline.recordOlderPage(outcome, cursor: tail, lineage: lineage)
            }
        }

        private func update(coverage: Coverage, represented: Set<NoteID>, timeline: TimelineSource, ctx: Source) -> LatestFetchState {
            let isNewer = direction == .newer
            let top = coverage.segments.first ?? []
            let tail = coverage.segments.last?.last
            let outcome = CatchUp.run(
                untilId: isNewer ? nil : tail,
                toward: isNewer ? top : [],
                budget: isNewer ? CatchUp.requestBudget : 1,
                isCancelled: { self.isCancelled },
            ) { cursor in
                ctx.req.requestTimelinePage(endpoint: timeline.endpoint.rawValue, untilId: cursor, reportErrors: !isNewer || cursor == nil)
            }
            guard !isCancelled else { return .failed }
            guard !outcome.ids.isEmpty else {
                switch outcome.stop {
                case .empty: return .empty
                case .connected: return .noVisibleNotes
                case .repeated where !isNewer: return .noVisibleNotes
                default: return .failed
                }
            }

            let ids = outcome.ids.filter { !represented.contains($0) }
            // Normal tail paging still enriches missing thread context. Refresh and gap
            // fills use embedded/local context only, so no hidden requests exceed the cap.
            if !isNewer { requestExtraNoteInfo(with: ids, ctx: ctx) }
            var rows = resolve(ids, timeline: timeline, ctx: ctx)
            let newGap = isNewer && !top.isEmpty && outcome.stop != .connected ? UUID() : nil
            if let newGap {
                rows.append(.gap(.init(id: newGap, state: outcome.stop == .budget ? .ready : .retry)))
            }

            var patchOrder: Int?
            timeline.beginTransaction { order in
                guard !self.isCancelled else { return }
                if isNewer { timeline.coverage.prepend(outcome.ids, gapID: newGap) }
                else { timeline.coverage.append(outcome.ids) }
                timeline.saveContiguousCache()
                guard !rows.isEmpty else { return }
                timeline.patches.append(.init(kind: isNewer ? .insert : .append, order: order, rows: rows))
                patchOrder = order
            }
            return patchOrder.map { .content(throughPatch: $0) } ?? .noVisibleNotes
        }

        private func fillGap(_ id: UUID, at index: Int, coverage: Coverage, represented: Set<NoteID>, timeline: TimelineSource, ctx: Source) {
            timeline.beginTransaction { order in
                timeline.patches.append(.init(kind: .splice(gapID: id), order: order, rows: [.gap(.init(id: id, state: .loading))]))
            }
            let outcome = CatchUp.run(
                untilId: coverage.segments[index].last,
                toward: coverage.segments[index + 1],
                isCancelled: { self.isCancelled },
            ) { cursor in
                ctx.req.requestTimelinePage(endpoint: timeline.endpoint.rawValue, untilId: cursor, reportErrors: false)
            }
            let connected = !isCancelled && outcome.stop == .connected
            let accepted = isCancelled ? [] : outcome.ids
            var rows = resolve(accepted.filter { !represented.contains($0) }, timeline: timeline, ctx: ctx)
            if !connected {
                rows.append(.gap(.init(id: id, state: outcome.stop == .budget ? .ready : .retry)))
            }
            timeline.beginTransaction { order in
                timeline.coverage.fill(at: index, with: accepted, connected: connected)
                timeline.saveContiguousCache()
                timeline.patches.append(.init(kind: .splice(gapID: id), order: order, rows: rows))
            }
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
