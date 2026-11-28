//
//  DrivePickerPagination.swift
//  Kimis
//

struct DrivePickerPagination {
    private(set) var cursor: String?
    private(set) var hasMore = true
    private(set) var canAutoload = true
    private var visitedCursors: Set<String> = []

    mutating func didLoad(nextCursor: String?) {
        guard let nextCursor, visitedCursors.insert(nextCursor).inserted else {
            hasMore = false
            return
        }
        cursor = nextCursor
        canAutoload = true
    }

    mutating func didFail() {
        // Leave the cursor available for a manual retry; bounce/scroll events
        // must not keep retrying a failing request.
        canAutoload = false
    }
}
