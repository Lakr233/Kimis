import Foundation

extension TimelineSource {
    /// Session-local pagination policy for the current tail. Prepending or deleting
    /// visible notes does not reset it; replacing the range supplies a new lineage.
    struct OlderPaging {
        enum Outcome: Equatable { case advanced, exhausted, failed, cancelled }

        private var lineage: Int?
        private var consumedCursors: Set<NoteID> = []
        private var exhausted = false
        private var nextRequestTime: TimeInterval = 0

        func canRequest(cursor: NoteID, lineage: Int, now: TimeInterval, userInitiated: Bool = false) -> Bool {
            guard userInitiated || now >= nextRequestTime else { return false }
            return self.lineage != lineage || (!exhausted && !consumedCursors.contains(cursor))
        }

        mutating func record(_ outcome: Outcome, cursor: NoteID, lineage: Int, now: TimeInterval) {
            guard outcome != .cancelled else { return }
            if self.lineage != lineage {
                self.lineage = lineage
                consumedCursors.removeAll()
                exhausted = false
            }
            switch outcome {
            case .advanced:
                consumedCursors.insert(cursor)
                nextRequestTime = now + 2
            case .exhausted:
                exhausted = true
                nextRequestTime = now + 2
            case .failed:
                // Leave the cursor retryable on a later user action, not a timer.
                nextRequestTime = now + 8
            case .cancelled:
                break
            }
        }

        /// A tail gesture can skip one hidden page. An explicit button tap requests
        /// one page. Neither schedules another fetch after this action completes.
        static func scan<Item>(
            from initialCursor: NoteID,
            userInitiated: Bool,
            isCancelled: () -> Bool = { false },
            request: (NoteID?) -> [NoteID?]?,
            resolve: ([NoteID]) -> [Item],
        ) -> (ids: [NoteID], items: [Item], outcome: Outcome) {
            var ids: [NoteID] = []
            var cursor = initialCursor
            for _ in 0 ..< (userInitiated ? 1 : 2) {
                let page = CatchUp.run(untilId: cursor, toward: [], isCancelled: isCancelled, request: request)
                switch page.stop {
                case .empty, .repeated: return (ids, [], .exhausted)
                case .cancelled, .paused: return ([], [], .cancelled)
                case .failed, .stalled, .budget, .crossed: return (ids, [], .failed)
                case .connected:
                    guard let next = page.ids.last else { return (ids, [], .failed) }
                    ids.append(contentsOf: page.ids)
                    cursor = next
                    let items = resolve(page.ids)
                    guard !isCancelled() else { return ([], [], .cancelled) }
                    if !items.isEmpty { return (ids, items, .advanced) }
                }
            }
            return (ids, [], .advanced)
        }
    }

    var tailLineage: Int { patches.last(where: { $0.kind == .replace })?.order ?? Int.min }

    func tailCursor(throughPatch: Int?, userInitiated: Bool) -> NoteID? {
        guard throughPatch == nil || throughPatch == dataSource.orderEqualAndBefore,
              let cursor = coverage.segments.last?.last,
              olderPaging.canRequest(
                  cursor: cursor, lineage: tailLineage, now: ProcessInfo.processInfo.systemUptime,
                  userInitiated: userInitiated,
              ) else { return nil }
        return cursor
    }
}
