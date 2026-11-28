import Foundation

extension TimelineSource {
    /// Session-local pagination policy for the current tail. Prepending newer
    /// notes does not reset it; replacing the loaded range supplies a new lineage.
    struct OlderPaging {
        private var lineage: Int?
        private var consumedCursors: Set<NoteID> = []
        private var exhausted = false
        private var nextRequestTime: TimeInterval = 0

        func canRequest(cursor: NoteID, lineage: Int, now: TimeInterval) -> Bool {
            guard now >= nextRequestTime else { return false }
            return self.lineage != lineage || (!exhausted && !consumedCursors.contains(cursor))
        }

        mutating func record(_ outcome: LatestFetchState, cursor: NoteID, lineage: Int, now: TimeInterval) {
            if self.lineage != lineage {
                self.lineage = lineage
                consumedCursors.removeAll()
                exhausted = false
            }
            switch outcome {
            case .content:
                consumedCursors.insert(cursor)
                nextRequestTime = now + 2
            case .empty, .noVisibleNotes:
                // A repeat-only/fully filtered page does not advance the tail.
                exhausted = true
                nextRequestTime = now + 2
            case .failed:
                // Leave the cursor retryable on a later user scroll, not a timer.
                nextRequestTime = now + 8
            case .loading:
                break
            }
        }
    }

    func recordOlderPage(_ outcome: LatestFetchState, cursor: NoteID, lineage: Int) {
        transactionQueue.sync(flags: .barrier) {
            olderPaging.record(outcome, cursor: cursor, lineage: lineage, now: ProcessInfo.processInfo.systemUptime)
        }
    }
}
