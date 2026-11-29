import Foundation

public extension TimelineSource {
    struct Gap: Equatable, Identifiable {
        public enum State: Equatable {
            case ready, retry, unavailable

            var canRequest: Bool { self == .ready || self == .retry }
        }
        public let id: UUID
        public let state: State
    }

    enum Row {
        case note(NoteNode)
        case gap(Gap)
    }

    // Each patch is applied in order by both the source and its views.
    enum PatchKind: Equatable {
        case insert
        case append
        case replace
        case remove(presentationIDs: Set<UUID>)
        case splice(gapID: UUID)

        var isSplice: Bool {
            if case .splice = self { return true }
            return false
        }
    }

    struct Patch {
        public let kind: PatchKind
        public let order: Int
        public let rows: [Row]

        public let revealsHead: Bool
        public let replacingPosts: Set<UUID>

        init(kind: PatchKind, order: Int, rows: [Row], revealsHead: Bool = false, replacingPosts: Set<UUID> = []) {
            self.kind = kind
            self.order = order
            self.rows = rows
            self.revealsHead = revealsHead
            self.replacingPosts = replacingPosts
        }

        func applying(to previous: [Row]) -> [Row] {
            let original = replacingPosts.isEmpty ? previous : Patch(
                kind: .remove(presentationIDs: replacingPosts), order: order, rows: [],
            ).applying(to: previous)
            switch kind {
            case .append: return original + rows
            case .insert: return rows + original
            case .replace: return rows
            case let .remove(ids):
                return original.filter {
                    if case let .note(node) = $0 { return !ids.contains(node.presentationID) }
                    return true
                }
            case let .splice(id):
                guard let index = original.firstIndex(where: {
                    if case let .gap(gap) = $0 { return gap.id == id }
                    return false
                }) else {
                    assertionFailure("A timeline splice must address an existing gap")
                    return original
                }
                var updated = original
                updated.replaceSubrange(index ... index, with: rows)
                return updated
            }
        }
    }

    struct DataSource {
        public let orderEqualAndBefore: Int
        public let rows: [Row]
        public var nodes: [NoteNode] {
            rows.compactMap { if case let .note(node) = $0 { node } else { nil } }
        }

        init(orderEqualAndBefore: Int, rows: [Row]) {
            self.orderEqualAndBefore = orderEqualAndBefore
            self.rows = rows
        }

        public init() {
            self.init(orderEqualAndBefore: Int.min, rows: [])
        }
    }

    func beginTransaction(_ calling: @escaping (_ order: Int) -> Void) {
        assert(!DispatchQueue.isCurrent(transactionQueue))
        let item = DispatchWorkItem(flags: .barrier) { [self] in
            patchOrderCounter += 1
            calling(patchOrderCounter)
            var processed = false
            for patch in patches where patch.order > dataSource.orderEqualAndBefore {
                processed = true
                dataSource = .init(orderEqualAndBefore: patch.order, rows: patch.applying(to: dataSource.rows))
            }
            if processed { updateAvailable.send(true) }
        }
        transactionQueue.sync(execute: item)
    }

    func obtainDataSource() -> DataSource {
        assert(!DispatchQueue.isCurrent(transactionQueue))
        return transactionQueue.sync { dataSource }
    }

    func obtainPatches(after: Int?) -> [Patch] {
        assert(!DispatchQueue.isCurrent(transactionQueue))
        return transactionQueue.sync {
            guard let after else { return patches }
            return patches.filter { $0.order > after }
        }
    }
}

private extension DispatchQueue {
    static func isCurrent(_ queue: DispatchQueue) -> Bool {
        let key = DispatchSpecificKey<Void>()

        queue.setSpecific(key: key, value: ())
        defer { queue.setSpecific(key: key, value: nil) }

        return DispatchQueue.getSpecific(key: key) != nil
    }
}
