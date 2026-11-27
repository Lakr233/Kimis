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
        var copyingContexts = false

        let item = DispatchWorkItem {
            guard self.canApplyPagerUpdate() else { return }
            original = self.patchResult
            width = self.bounds.width
            copyingContexts = self.usesList
        }
        DispatchQueue.main.asyncAndWait(execute: item)

        guard var rollingBuild = original, width > 0 else { return }

        if rollingBuild.order == Self.initialPatchOrder {
            let upstream = timeline.obtainDataSource()
            let compile = PatchResult(
                order: upstream.orderEqualAndBefore,
                context: Self.translate(rawNodes: upstream.nodes),
            )
            reloadWithRenderOnly(source: compile, usingWidth: width, copyingContexts: copyingContexts)
        } else {
            let patches = timeline.obtainPatches(after: rollingBuild.order)
            print("[*] timeline table view fetched \(patches.count) patches")
            if patches.isEmpty {
                reloadWithRenderOnly(source: rollingBuild, usingWidth: width, copyingContexts: copyingContexts)
            } else {
                for patch in patches {
                    guard kApplyPatchAndRenderWithReload(
                        transactionApplyTo: &rollingBuild,
                        tableViewWidth: width,
                        patch: patch,
                        copyingContexts: copyingContexts,
                    ) else { return }
                }
            }
        }
    }

    private func kApplyPatchAndRenderWithReload(
        transactionApplyTo patchContainer: inout PatchResult,
        tableViewWidth width: CGFloat,
        patch: TimelineSource.Patch,
        copyingContexts: Bool,
    ) -> Bool {
        assert(DispatchQueue.isCurrent(_dataBuildQueue))

        var insertContentHeight = false
        var resetToTop = false
        if patch.kind == .insert {
            var canApply = false
            DispatchQueue.main.asyncAndWait(execute: DispatchWorkItem {
                canApply = self.canApplyPrepend()
            })
            guard canApply else { return false }
        }
        let ctx = Self.translate(rawNodes: patch.nodes)

        switch patch.kind {
        case .replace:
            patchContainer = .init(
                order: patch.order,
                context: ctx,
            )
            resetToTop = true
        case .insert:
            patchContainer = .init(
                order: patch.order,
                context: ctx + patchContainer.context,
            )
            insertContentHeight = true
        case .append:
            patchContainer = .init(
                order: patch.order,
                context: patchContainer.context + ctx,
            )
        }

        let result = Self.preparedResult(patchContainer, copyingContexts: copyingContexts)
        let renderTarget = result.context
        let render = DispatchWorkItem {
            NoteCell.Context.renderLayouts(for: renderTarget, width: width, capturingTimelineRevision: copyingContexts)
        }
        renderQueue.asyncAndWait(execute: render)

        var applied = false
        let item = DispatchWorkItem {
            guard self.canApplyPagerUpdate(), self.bounds.width == width else { return }
            guard !insertContentHeight || self.canApplyPrepend() else { return }
            self.applyDataSource(
                result,
                insertContentHeight: insertContentHeight,
                resetToTop: resetToTop,
            )
            self.didRender(usingWidth: width)
            applied = true
        }
        DispatchQueue.main.asyncAndWait(execute: item)
        // A skipped patch must be replayed from the last committed order, not bypassed.
        return applied
    }

    private func reloadWithRenderOnly(source: PatchResult, usingWidth width: CGFloat, copyingContexts: Bool) {
        let source = Self.preparedResult(source, copyingContexts: copyingContexts)
        print("[*] timeline table view calling reload with render only")
        let render = DispatchWorkItem {
            NoteCell.Context.renderLayouts(for: source.context, width: width, capturingTimelineRevision: copyingContexts)
        }
        renderQueue.asyncAndWait(execute: render)
        let item = DispatchWorkItem {
            guard self.canApplyPagerUpdate(), self.bounds.width == width else { return }
            self.refreshDisplay(source)
            self.didRender(usingWidth: width)
        }
        DispatchQueue.main.asyncAndWait(execute: item)
    }

    func applyDataSource(_ targetResult: PatchResult, insertContentHeight: Bool = false, resetToTop: Bool = false) {
        print("[*] timeline table view calling reload with source order at \(targetResult.order) insert \(insertContentHeight)")
        assert(Thread.isMainThread)

        let previousResult = patchResult
        let previousOffset = scrollView.contentOffset
        let previousHeight = scrollView.contentSize.height

        let retainedViewport = (resetToTop && !isActive) || (shouldRestoreAfterListApply && !resetToTop) ? viewportSnapshot() : nil
        var focus = previousOffset

        display(targetResult, replacing: resetToTop)
        if resetToTop {
            focus.y = -scrollView.adjustedContentInset.top
            guider?.setCountMax(0)
            guider?.dismiss()
        }

        if insertContentHeight {
            if !usesList { focus.y += scrollView.contentSize.height - previousHeight }

            let currentNotes = targetResult
                .context
                .count(where: { !$0.kind.isSupplymentKind })

            let previousNotes = previousResult
                .context
                .count(where: { !$0.kind.isSupplymentKind })

            let newNotesCount = currentNotes - previousNotes
            if newNotesCount > 0 {
                guider?.setCountMax(newNotesCount, appending: true)
                presentNewItemGuider()
            }
        }

        if let retainedViewport {
            restoreViewport(retainedViewport)
        } else if resetToTop || focus != previousOffset {
            print("[*] timeline table view move content offset \(previousOffset.y) -> \(focus.y)")
            scrollView.setContentOffset(focus, animated: false)
        }
    }

    static func translate(rawNodes: [NoteNode]) -> [NoteCell.Context] {
        struct Role: Hashable {
            let noteId: NoteID
            let kind: NoteCell.CellKind
        }
        return rawNodes.flatMap { node in
            let rows = node.translateToContext()
            var occurrences: [Role: Int] = [:]
            for row in rows {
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
