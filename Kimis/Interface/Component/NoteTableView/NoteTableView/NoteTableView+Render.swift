//
//  NoteTableView+Render.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/11/22.
//

import UIKit

private extension Array {
    func splitInSubArrays(into size: Int) -> [[Element]] {
        (0 ..< size).map {
            stride(from: $0, to: count, by: size).map { self[$0] }
        }
    }
}

extension NoteCell.Context {
    static func renderLayouts(
        for target: [NoteCell.Context],
        width: CGFloat,
        contentSizeCategory: UIContentSizeCategory,
        capturingTimelineRevision: Bool = false,
    ) {
        func renderRow(_ context: NoteCell.Context) {
            context.renderLayout(usingWidth: width, contentSizeCategory: contentSizeCategory)
            if capturingTimelineRevision {
                context.timelineRevision = .init(snapshotHash: context.snapshot?.hashValue, connectors: context.connectors)
            }
        }
        let cores = ProcessInfo.processInfo.processorCount
        if target.count < cores * 5 {
            target.forEach(renderRow)
        } else {
            let each = Int(target.count / cores)
            let jobs = target.splitInSubArrays(into: each)

            let group = DispatchGroup()
            for item in jobs {
                group.enter()
                let thread = Thread {
                    defer { group.leave() }
                    item.forEach(renderRow)
                }
                thread.qualityOfService = Thread.current.qualityOfService
                thread.start()
            }
            group.wait()
        }
    }
}

extension NoteTableView {
    func requestRenderUpdateReload(
        target: [NoteCell.Context], width: CGFloat, contentSizeCategory: UIContentSizeCategory, ticket: UUID,
    ) {
        let renderBegin = Date()
        NoteCell.Context.renderLayouts(for: target, width: width, contentSizeCategory: contentSizeCategory)
        print(
            """
            [Render] initialized render request
                \(ticket.uuidString)
                width: \(width)
                items: \(target.count)
                time: \(Int(abs(renderBegin.timeIntervalSinceNow) * 1000))ms
            """,
        )
        withMainActor {
            self.footerProgressWorkingJobs -= 1
            guard self.renderTicket == ticket, self.bounds.width == width,
                  self.traitCollection.preferredContentSizeCategory == contentSizeCategory else { return }
            self.requestReload(toTarget: target, contentSizeCategory: contentSizeCategory)
        }
    }
}
