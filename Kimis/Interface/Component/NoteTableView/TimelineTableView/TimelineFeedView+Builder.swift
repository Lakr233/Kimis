//
//  TimelineFeedView+Builder.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/12/7.
//

import UIKit

extension TimelineFeedView {
    func preparePatchesIfNeededAndRenderUpdate() {
        assert(DispatchQueue.isCurrent(_dataBuildQueue))
        guard source != nil else { return }

        var original: PatchResult?
        var width: CGFloat = 0
        var contentSizeCategory: UIContentSizeCategory = .large
        var capturesRevision = false

        let item = DispatchWorkItem {
            guard self.canApplyPagerUpdate(allowInitialRender: true) else { return }
            original = self.patchResult
            width = self.bounds.width
            contentSizeCategory = self.traitCollection.preferredContentSizeCategory
            capturesRevision = self.usesList
        }
        DispatchQueue.main.asyncAndWait(execute: item)

        guard var rollingBuild = original, width > 0 else { return }

        if rollingBuild.order == Self.initialPatchOrder {
            let upstream = timeline.obtainDataSource()
            let compile = PatchResult(
                order: upstream.orderEqualAndBefore,
                context: translate(rows: upstream.rows),
            )
            reloadWithRenderOnly(
                source: compile, usingWidth: width, contentSizeCategory: contentSizeCategory,
                capturesRevision: capturesRevision,
            )
        } else {
            let patches = timeline.obtainPatches(after: rollingBuild.order)
            print("[*] timeline table view fetched \(patches.count) patches")
            if patches.isEmpty {
                reloadWithRenderOnly(
                    source: rollingBuild, usingWidth: width, contentSizeCategory: contentSizeCategory,
                    capturesRevision: capturesRevision,
                )
            } else {
                for patch in patches {
                    guard kApplyPatchAndRenderWithReload(
                        transactionApplyTo: &rollingBuild,
                        tableViewWidth: width,
                        patch: patch,
                        contentSizeCategory: contentSizeCategory,
                        capturesRevision: capturesRevision,
                    ) else { return }
                }
            }
        }
    }

    private func kApplyPatchAndRenderWithReload(
        transactionApplyTo patchContainer: inout PatchResult,
        tableViewWidth width: CGFloat,
        patch: TimelineSource.Patch,
        contentSizeCategory: UIContentSizeCategory,
        capturesRevision: Bool,
    ) -> Bool {
        assert(DispatchQueue.isCurrent(_dataBuildQueue))

        var insertContentHeight = false
        var resetToTop = false
        let spliceID: UUID? = if case let .splice(id) = patch.kind { id } else { nil }
        let deleted: Set<UUID> = if case let .remove(ids) = patch.kind { ids } else { [] }
        let removed = deleted.union(patch.replacingPosts)
        let preserveViewport = !removed.isEmpty || spliceID != nil || (patch.kind == .insert && patch.rows.contains {
            if case .gap = $0 { return true }
            return false
        })
        if spliceID == nil, patch.kind == .insert || preserveViewport {
            var canApply = false
            DispatchQueue.main.asyncAndWait(execute: DispatchWorkItem {
                canApply = self.canApplyPrepend(includingLegacy: preserveViewport || patch.revealsHead)
            })
            guard canApply else { return false }
        }
        let ctx = translate(rows: patch.rows, countsTowardUnread: spliceID == nil)

        let gapSplice = spliceID.map { id in
            (id, Set(ctx.compactMap { item in
                guard case .note = item.timelineID else { return nil as NoteCell.Context.TimelineID? }
                return item.timelineID
            }))
        }

        let remaining = removed.isEmpty ? patchContainer.context : patchContainer.context.filter { item in
            switch item.timelineID {
            case let .note(row): return row.nodePresentationID.map { !removed.contains($0) } ?? true
            case let .separator(id): return !removed.contains(id)
            default: return true
            }
        }
        switch patch.kind {
        case .replace:
            patchContainer = .init(
                order: patch.order,
                context: ctx,
            )
            resetToTop = true
        case .remove:
            patchContainer = .init(order: patch.order, context: remaining)
        case .insert:
            patchContainer = .init(
                order: patch.order,
                context: ctx + remaining,
            )
            insertContentHeight = true
        case let .splice(gapID):
            var context = remaining
            guard let index = context.firstIndex(where: { $0.timelineID == .gap(gapID) }) else {
                assertionFailure("Cannot splice a missing timeline gap")
                return false
            }
            context.replaceSubrange(index ... index, with: ctx)
            patchContainer = .init(order: patch.order, context: context)
        case .append:
            patchContainer = .init(
                order: patch.order,
                context: remaining + ctx,
            )
        }

        let result = Self.preparedResult(patchContainer)
        let renderTarget = result.context
        let render = DispatchWorkItem {
            NoteCell.Context.renderLayouts(
                for: renderTarget, width: width, contentSizeCategory: contentSizeCategory,
                capturingTimelineRevision: capturesRevision,
            )
        }
        renderQueue.asyncAndWait(execute: render)

        var applied = false
        let item = DispatchWorkItem {
            guard self.canApplyRender(width: width, contentSizeCategory: contentSizeCategory) else { return }
            if spliceID == nil, insertContentHeight || preserveViewport {
                guard self.canApplyPrepend(includingLegacy: preserveViewport || patch.revealsHead) else { return }
            }
            // Reconciliation can rebuild a standalone post inside a reply group;
            // keep its semantic anchor available even if its presentation UUID changed.
            let excludedFromAnchor = deleted
            self.prepareViewportForFontChange(to: contentSizeCategory, excluding: excludedFromAnchor)
            self.applyDataSource(
                result,
                insertContentHeight: insertContentHeight,
                resetToTop: resetToTop,
                preserveViewport: preserveViewport,
                removed: excludedFromAnchor,
                gapSplice: gapSplice,
                revealsHead: patch.revealsHead,
            )
            self.didRender(usingWidth: width, contentSizeCategory: contentSizeCategory)
            applied = true
        }
        DispatchQueue.main.asyncAndWait(execute: item)
        // A skipped patch must be replayed from the last committed order, not bypassed.
        return applied
    }

    private func reloadWithRenderOnly(
        source: PatchResult, usingWidth width: CGFloat, contentSizeCategory: UIContentSizeCategory, capturesRevision: Bool,
    ) {
        let source = Self.preparedResult(source)
        print("[*] timeline table view calling reload with render only")
        let render = DispatchWorkItem {
            NoteCell.Context.renderLayouts(
                for: source.context, width: width, contentSizeCategory: contentSizeCategory,
                capturingTimelineRevision: capturesRevision,
            )
        }
        renderQueue.asyncAndWait(execute: render)
        let item = DispatchWorkItem {
            guard self.canApplyRender(
                width: width, contentSizeCategory: contentSizeCategory, allowInitialRender: !source.context.isEmpty,
            ) else { return }
            self.prepareViewportForFontChange(to: contentSizeCategory)
            self.refreshDisplay(source)
            self.didRender(usingWidth: width, contentSizeCategory: contentSizeCategory)
        }
        DispatchQueue.main.asyncAndWait(execute: item)
    }

    func applyDataSource(
        _ targetResult: PatchResult,
        insertContentHeight: Bool = false,
        resetToTop: Bool = false,
        preserveViewport: Bool = false,
        removed: Set<UUID> = [],
        gapSplice: (id: UUID, rows: Set<NoteCell.Context.TimelineID>)? = nil,
        revealsHead: Bool = false,
    ) {
        print("[*] timeline table view calling reload with source order at \(targetResult.order) insert \(insertContentHeight)")
        assert(Thread.isMainThread)

        let previousResult = patchResult
        let gapIndex = gapSplice.flatMap { splice in previousResult.context.firstIndex { $0.timelineID == .gap(splice.id) } }
        let previousOffset = scrollView.contentOffset
        let previousHeight = scrollView.contentSize.height

        let top = -scrollView.adjustedContentInset.top
        let followsNewHead = revealsHead && isActive && previousOffset.y <= top + 1 && !pullToRefresh.isRefreshing
        let shouldKeepAnchor = !followsNewHead && (revealsHead || preserveViewport || (resetToTop && !isActive)
            || (shouldRestoreAfterListApply && !resetToTop))
        let retainedViewport = shouldKeepAnchor ? viewportSnapshot(excluding: removed) : nil
        var focus = previousOffset

        display(targetResult, replacing: resetToTop)
        if resetToTop {
            focus.y = -scrollView.adjustedContentInset.top
            guider?.setCountMax(0)
            guider?.dismiss()
        }

        if insertContentHeight, !followsNewHead {
            if !usesList { focus.y += scrollView.contentSize.height - previousHeight }

            let currentNotes = targetResult
                .context
                .count(where: { !$0.kind.isSupplymentKind && $0.countsTowardTimelineUnread })

            let previousNotes = previousResult
                .context
                .count(where: { !$0.kind.isSupplymentKind && $0.countsTowardTimelineUnread })

            let newNotesCount = currentNotes - previousNotes
            if newNotesCount > 0 {
                guider?.setCountMax(newNotesCount, appending: true)
                presentNewItemGuider()
            }
        }

        if followsNewHead {
            let newestOffset = CGPoint(x: previousOffset.x, y: -scrollView.adjustedContentInset.top)
            if scrollView.contentOffset != newestOffset { scrollView.setContentOffset(newestOffset, animated: false) }
        } else if let retainedViewport {
            restoreViewport(retainedViewport)
        } else if resetToTop || focus != previousOffset {
            print("[*] timeline table view move content offset \(previousOffset.y) -> \(focus.y)")
            scrollView.setContentOffset(focus, animated: false)
        }
        if let gapSplice, let gapIndex, !gapSplice.rows.isEmpty {
            // If the reader is on the older side, the stable edge is the bottom.
            let anchorIndex = retainedViewport?.row.flatMap { anchor in
                previousResult.context.firstIndex { $0.timelineID == .note(anchor) }
            }
            revealGapRows(gapSplice.rows, fromBottom: (anchorIndex ?? gapIndex) >= gapIndex)
        }
        if !removed.isEmpty {
            if targetResult.context.isEmpty { guider?.setCountMax(0) }
            else { updateGuiderCount() }
        }
    }

    private func translate(rows: [TimelineSource.Row], countsTowardUnread: Bool = true) -> [NoteCell.Context] {
        struct Role: Hashable {
            let noteId: NoteID
            let kind: NoteCell.CellKind
        }
        return rows.flatMap { row in
            let node: NoteNode
            switch row {
            case let .gap(gap):
                let context = NoteCell.Context(kind: .timelineGap)
                context.timelineID = .gap(gap.id)
                context.timelineGap = gap
                return [context]
            case let .note(value): node = value
            }
            let rows = node.translateToContext()
            var occurrences: [Role: Int] = [:]
            for row in rows {
                row.countsTowardTimelineUnread = countsTowardUnread
                guard let noteId = row.noteId else { continue }
                let role = Role(noteId: noteId, kind: row.kind)
                let occurrence = occurrences[role, default: 0]
                occurrences[role] = occurrence + 1
                row.timelineID = .note(.init(
                    noteId: noteId, kind: row.kind.rawValue, occurrence: occurrence,
                    nodeId: node.main, nodePresentationID: node.presentationID,
                ))
            }
            let separator = NoteCell.Context(kind: .separator)
            separator.timelineID = .separator(node.presentationID)
            return rows + [separator]
        }
    }
}
