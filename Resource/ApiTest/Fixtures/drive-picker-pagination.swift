// Compile with DrivePickerPagination.swift and run the resulting executable.
@main
struct DrivePickerPaginationFixture {
    static func main() {
        var state = DrivePickerPagination()
        precondition(state.cursor == nil && state.hasMore && state.canAutoload)

        state.didFail()
        precondition(state.cursor == nil && state.hasMore && !state.canAutoload)

        state.didLoad(nextCursor: "first")
        precondition(state.cursor == "first" && state.hasMore && state.canAutoload)

        state.didFail()
        precondition(state.cursor == "first" && state.hasMore && !state.canAutoload)

        state.didLoad(nextCursor: "second")
        precondition(state.cursor == "second" && state.hasMore && state.canAutoload)

        state.didLoad(nextCursor: "first")
        precondition(state.cursor == "second" && !state.hasMore, "A cursor loop must terminate")

        state = DrivePickerPagination()
        state.didLoad(nextCursor: "first")
        state.didLoad(nextCursor: nil)
        precondition(!state.hasMore, "An empty success is terminal, unlike a failure")

        state = DrivePickerPagination()
        state.didLoad(nextCursor: "same")
        state.didLoad(nextCursor: "same")
        precondition(!state.hasMore, "A stalled cursor must terminate")
        print("Drive pagination fixture passed")
    }
}
