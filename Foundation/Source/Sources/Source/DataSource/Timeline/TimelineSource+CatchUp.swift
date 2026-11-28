import Foundation

extension TimelineSource {
    /// Per-endpoint, session-only coverage of top-level server IDs, newest first.
    /// Only top-level response IDs qualify, including muted or undecodable notes,
    /// but never the reply/renote context used just for presentation.
    struct Coverage {
        private(set) var segments: [[NoteID]] = []
        private(set) var gapIDs: [UUID] = []

        init(cachedIDs: [NoteID] = []) {
            if !cachedIDs.isEmpty { segments = [cachedIDs] }
        }

        mutating func prepend(_ ids: [NoteID], gapID: UUID?) {
            guard !ids.isEmpty else { return }
            if let gapID {
                segments.insert(ids, at: 0)
                gapIDs.insert(gapID, at: 0)
            } else if segments.isEmpty {
                segments = [ids]
            } else {
                segments[0].insert(contentsOf: ids, at: 0)
            }
        }

        mutating func append(_ ids: [NoteID]) {
            if segments.isEmpty { segments = ids.isEmpty ? [] : [ids] }
            else { segments[segments.count - 1].append(contentsOf: ids) }
        }

        mutating func fill(at index: Int, with ids: [NoteID], connected: Bool) {
            segments[index].append(contentsOf: ids)
            if connected {
                let older = segments.remove(at: index + 1)
                segments[index].append(contentsOf: older)
                gapIDs.remove(at: index)
            }
        }
    }

    enum CatchUp {
        static let requestBudget = 4 // The initial latest page counts, not just continuations.

        struct Result {
            enum Stop: Equatable { case connected, budget, paused, repeated, stalled, crossed, empty, failed, cancelled }
            let ids: [NoteID]
            let stop: Stop

            var gapState: Gap.State? {
                switch stop {
                case .connected: nil
                case .budget, .paused: .ready
                case .failed, .cancelled: .retry
                // A successful response we cannot safely advance past must not
                // keep offering the same cursor. Leave the old segment intact.
                case .crossed, .empty, .repeated, .stalled: .unavailable
                }
            }
        }

        /// Misskey's untilId query walks strictly descending top-level IDs. Validate each
        /// page before moving the cursor: a missing/reordered ID could otherwise hide
        /// another note above the next cursor. Only a real overlap can close a gap.
        static func run(
            untilId: NoteID? = nil,
            toward olderSegment: [NoteID],
            budget: Int = requestBudget,
            isCancelled: () -> Bool = { false },
            shouldRequest: () -> Bool = { true },
            request: (NoteID?) -> [NoteID?]?,
        ) -> Result {
            let olderIDs = Set(olderSegment)
            let lowerBound = olderSegment.first
            var ids: [NoteID] = []
            var cursor = untilId
            for _ in 0 ..< budget {
                guard !isCancelled() else { return .init(ids: ids, stop: .cancelled) }
                guard shouldRequest() else { return .init(ids: ids, stop: .paused) }
                let page = request(cursor)
                guard !isCancelled() else { return .init(ids: ids, stop: .cancelled) }
                guard let page else { return .init(ids: ids, stop: .failed) }
                guard !page.isEmpty else { return .init(ids: ids, stop: .empty) }

                var previous = cursor
                var pageIDs: [NoteID] = []
                for rawID in page {
                    guard let id = rawID, !id.isEmpty else { return .init(ids: ids, stop: .stalled) }
                    if let previous, id > previous { return .init(ids: ids, stop: .stalled) }
                    if id == previous { continue } // Some servers include the cursor or repeat rows.
                    previous = id
                    pageIDs.append(id)
                }
                guard !pageIDs.isEmpty else { return .init(ids: ids, stop: .repeated) }
                ids.append(contentsOf: pageIDs.prefix { id in lowerBound.map { id > $0 } ?? true })
                if pageIDs.contains(where: olderIDs.contains) { return .init(ids: ids, stop: .connected) }
                // Unknown IDs on the other side are not proof, nor safe cursors.
                if let previous, let lowerBound, previous < lowerBound { return .init(ids: ids, stop: .crossed) }
                if olderSegment.isEmpty { return .init(ids: ids, stop: .connected) } // Cold load or older paging.
                cursor = ids.last
            }
            return .init(ids: ids, stop: .budget)
        }
    }
}
