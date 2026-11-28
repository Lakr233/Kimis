//
//  TextParser+Body.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/5/3.
//

import Foundation
import UIKit

extension TextParser {
    func compileNoteBody(
        withNote note: Note?,
        removeDuplicatedNewLines: Bool = false,
        inlineImageWidth: CGFloat? = nil,
        contentSizeCategory: UIContentSizeCategory? = nil,
    ) -> NSMutableAttributedString {
        guard let note else { return .init(string: "") }
        guard let user = source?.users.retain(note.userId) else { return .init(string: "") }

        let previousCategory = options.contentSizeCategory
        if let contentSizeCategory { options.contentSizeCategory = contentSizeCategory }
        defer {
            if contentSizeCategory != nil { options.contentSizeCategory = previousCategory }
        }

        var content = note.text
        content = content.replacingOccurrences(of: "\u{034F}", with: "")
        while removeDuplicatedNewLines, content.contains("\n\n") {
            content = content.replacingOccurrences(of: "\n\n", with: "\n")
        }
        let body = NSMutableAttributedString(string: content)
        if let inlineImageWidth {
            replaceMarkdownImages(
                in: body,
                usingWidth: inlineImageWidth,
                requiresReveal: note.contentWarning != nil || note.attachments.contains(where: \.isSensitive),
            )
        }
        // The warning still uses the regular MFM renderer; only the actual body can embed images.
        let ans = NSMutableAttributedString(string: note.contentWarning.map { $0 + "\n" } ?? "")
        ans.append(body)

        if options.compactPreview {
            enumeratedModifyingWithRegex(withinString: ans, matching: .repliesMentionPrefix) { string in
                if string.length < 30 { return string }
                return NSMutableAttributedString(string: "`[@...]` ", attributes: [
                    .foregroundColor: UIColor.accent,
                ])
            }
        }

        _ = finalize(ans, defaultHost: user.host)
        if inlineImageWidth != nil { placeMarkdownImagesOnOwnLines(in: ans) }
        return ans
    }

    func compileRenoteHint(withRenote note: Note?) -> NSMutableAttributedString {
        guard let note else { return .init() }
        guard let user = source?.users.retain(note.userId) else { return .init(string: "") }
        var desc = note.url?.absoluteString
        if desc == nil { desc = "https://\(user.host)/notes/\(note.noteId)" }
        if desc == nil { desc = note.noteId }
        guard let desc else { return .init() }
        let ans = NSMutableAttributedString(string: "RE: \(desc)", attributes: [
            .font: getFont(size: size.foot, weight: weight.foot),
            .foregroundColor: color.secondary,
        ])
        return finalize(ans, defaultHost: user.host)
    }
}
