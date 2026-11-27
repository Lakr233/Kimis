//
//  TimelineSource.swift
//
//
//  Created by Lakr Aream on 2022/11/16.
//

import Combine
import Foundation
import Network
import Storage

private let kMaxTimelineNodeCount = 512
private let orderCounterStart = Int.min + 100

public class TimelineSource: ObservableObject {
    weak var ctx: Source?

    let fetcherQueue = OperationQueue()
    let fetcherSenderLock = NSLock()
    let transactionQueue = DispatchQueue(label: "wiki.qaq.timeline.transaction", attributes: .concurrent)

    // 保存一份缓存的 dataSource
    var dataSource: DataSource = .init(orderEqualAndBefore: Int.min, nodes: [])

    // 记录全部的 patch
    // UI 层拥有任意时刻的 dataSource 在请求 patches 之后都能构建出最新的 dataSource
    var patches: [Patch] = [] { didSet { updateAvailable.send(true) } }
    var patchOrderCounter: Int = orderCounterStart // 全局唯一自增 超过 Int.max 不如让程序崩溃

    // Guarded by fetcherSenderLock. An empty/failed first fetch still requires an explicit retry.
    var hasRequestedInitialUpdate = false

    public enum LatestFetchState: Equatable {
        case loading
        case empty
        case failed
        case noVisibleNotes
        case content(throughPatch: Int)
    }

    @Published public private(set) var latestFetchState: LatestFetchState = .loading
    @Published public internal(set) var updating: Bool = false

    func publishLatestFetchState(_ state: LatestFetchState) {
        DispatchQueue.main.async { [weak self] in self?.latestFetchState = state }
    }

    public let endpoint: Endpoint
    public let updateAvailable = CurrentValueSubject<Bool, Never>(true)

    @PropertyStorage
    public var pointOfInterest: NoteID?

    // Main-thread-only session state shared between the compact and large timeline layouts.
    public struct Viewport {
        public struct Row: Hashable {
            public let noteId: NoteID
            public let kind: String
            public let occurrence: Int
            public let nodeId: NoteID?
            public let nodePresentationID: UUID?

            public init(noteId: NoteID, kind: String, occurrence: Int, nodeId: NoteID? = nil, nodePresentationID: UUID? = nil) {
                self.noteId = noteId
                self.kind = kind
                self.occurrence = occurrence
                self.nodeId = nodeId
                self.nodePresentationID = nodePresentationID
            }

            public func index(in rows: [Row?]) -> Int? {
                if let nodeId {
                    if let index = rows.firstIndex(of: self) { return index }
                    // A replacement may recreate nodes. Never pick an arbitrary duplicate.
                    var match: Int?
                    for (index, candidate) in rows.enumerated() {
                        guard let candidate, candidate.nodeId == nodeId, candidate.noteId == noteId,
                              candidate.kind == kind, candidate.occurrence == occurrence else { continue }
                        guard match == nil else { return nil }
                        match = index
                    }
                    return match
                }
                // Older anchors used a feed-wide occurrence instead of a node-local identity.
                guard occurrence >= 0 else { return nil }
                var remaining = occurrence
                for (index, candidate) in rows.enumerated() where candidate?.noteId == noteId && candidate?.kind == kind {
                    if remaining == 0 { return index }
                    remaining -= 1
                }
                return nil
            }
        }

        public let owner: UUID
        public let row: Row?
        public let offsetInRow: Double
        public let offsetFromTop: Double

        public init(owner: UUID, row: Row?, offsetInRow: Double, offsetFromTop: Double) {
            self.owner = owner
            self.row = row
            self.offsetInRow = offsetInRow
            self.offsetFromTop = offsetFromTop
        }
    }

    public var viewport: Viewport?

    @PropertyStorage
    var requestIR: Set<NoteID>
    // 只保存请求的 note 稍后使用时间对新请求进行过滤时使用

    public enum FetchDirection: String {
        case newer
        case older
    }

    init(context: Source, endpoint: Endpoint, cache: Properties) {
        ctx = context
        self.endpoint = endpoint

        _requestIR = .init(key: endpoint.cacheKey, defaultValue: [], storage: cache)
        _pointOfInterest = .init(key: endpoint.focusKey, defaultValue: nil, storage: cache)

        // Keep an upper bound on the number of cached requests resolved on initialization.
        var initialIR = _requestIR.wrappedValue
            .compactMap { context.notes.retain($0) }
            .sorted { $0.date > $1.date }
        if initialIR.count > kMaxTimelineNodeCount { initialIR.removeLast(initialIR.count - kMaxTimelineNodeCount) }
        let resolver = NoteTreeResolver(requirements: initialIR.map(\.id), storage: context.notes)
        let initialBuild = filteringMuted(nodes: resolver.resolve())

        print("[*] initialized data source with \(initialBuild.count) nodes and")
        dataSource = .init(orderEqualAndBefore: orderCounterStart, nodes: initialBuild)
        patches.append(.init(kind: .replace, order: orderCounterStart, nodes: initialBuild))

        updateAvailable.send(true)
    }

    static func makeCacheStorage(in storeRoot: URL) -> Properties {
        // Legacy timelineIR/focus have no endpoint provenance. Leave them alone, and keep
        // the new keys out of properties.list so older versions can still decode that file.
        Properties(storeLocation: storeRoot.appendingPathComponent("timeline.properties.list"))
    }

    func isNoteNodeMuted(_ node: NoteNode) -> Bool {
        guard let ctx else { return false }
        if ctx.isNoteMuted(noteId: node.main) { return true }
        for replySectin in node.replies {
            for reply in replySectin.list {
                if ctx.isNoteMuted(noteId: reply) { return true }
            }
        }
        return false
    }

    func filteringMuted(nodes: [NoteNode]) -> [NoteNode] {
        nodes.filter { !self.isNoteNodeMuted($0) }
    }

    func deleteNote(noteId: String) {
        print("[*] begin delete operation \(noteId)")
        beginTransaction { order in
            let currentDataSource = self.dataSource
            let remainingNodes = currentDataSource.nodes.filter { !$0.representedNotes().contains(noteId) }
            if self.requestIR.contains(noteId) { self.requestIR.remove(noteId) }
            guard remainingNodes.count != currentDataSource.nodes.count else { return }
            self.patches.append(.init(kind: .replace, order: order, nodes: remainingNodes))
        }
    }
}
