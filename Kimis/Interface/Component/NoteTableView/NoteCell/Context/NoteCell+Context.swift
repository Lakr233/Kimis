//
//  NoteCell+Context.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/18.
//

import Combine
import Foundation
import Source
import UIKit

extension NoteCell {
    class Context: Identifiable, Hashable, Equatable {
        weak var source: Source? = Account.shared.source

        var id: Int { hashValue }

        let kind: CellKind
        var cellId: String { kind.cellId }

        let noteId: String?
        var connectors: Set<ConnectorDirection>
        var disablePaddingAfter: Bool = false
        var disableRenoteOptomization: Bool = false
        var disableOperationStrip: Bool = false
        var disablePreviewReason: Bool = false

        // Populated only by the timeline's node-to-row projection.
        enum TimelineID: Hashable {
            case note(TimelineSource.Viewport.Row)
            case separator(UUID)
            case gap(UUID)
        }

        var timelineID: TimelineID?
        var timelineGap: TimelineSource.Gap?
        var countsTowardTimelineUnread = true

        struct TimelineRevision: Equatable {
            let snapshotHash: Int?
            let connectors: Set<ConnectorDirection>
        }

        var timelineRevision: TimelineRevision?
        var cellHeight: CGFloat = 0
        var contentSizeCategory: UIContentSizeCategory = .large

        // Never edit a mounted snapshot on a render worker. These are the inputs only.
        func copyForLayout() -> Context {
            let copy = Context(kind: kind, noteId: noteId, connectors: connectors)
            copy.source = source
            copy.timelineID = timelineID
            copy.timelineGap = timelineGap
            copy.countsTowardTimelineUnread = countsTowardTimelineUnread
            copy.disablePaddingAfter = disablePaddingAfter
            copy.disableRenoteOptomization = disableRenoteOptomization
            copy.disableOperationStrip = disableOperationStrip
            copy.disablePreviewReason = disablePreviewReason
            return copy
        }

        var snapshot: (any AnySnapshot)?

        init(
            kind: NoteCell.CellKind,
            noteId: String? = nil,
            connectors: Set<ConnectorDirection> = [],
        ) {
//            assert(!Thread.isMainThread || kind.isSupplymentKind)
            self.kind = kind
            self.noteId = noteId
            self.connectors = connectors
            if let height = kind.designatedHeight { cellHeight = height }
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(kind)
            hasher.combine(noteId)
            hasher.combine(connectors)
            if case let .gap(id) = timelineID { hasher.combine(id) }
        }

        static func == (lhs: NoteCell.Context, rhs: NoteCell.Context) -> Bool {
            lhs.hashValue == rhs.hashValue
        }
    }
}
